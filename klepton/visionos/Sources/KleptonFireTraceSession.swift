import Foundation

// A lifecycle/lease adapter only. It neither starts from operation tokens nor
// records native input, reads tracking, waits for IO, or changes gameplay.
final class KleptonFireTraceSession:@unchecked Sendable {
    typealias Capture=KleptonPewTraceCapture
    struct NativeOperations {
        // Bounded collector-only calls. Never call input/VR locks, IO, recorder
        // or adapter callbacks from these closures. No waiting for a writer.
        let begin:(Capture.SessionIdentity)->UInt64?
        let stop:(UInt64)->Bool
    }
    struct Lease:Equatable,Sendable {
        let recorderLifetime:UUID,nativeEpoch:UInt64,startRevision:UInt64
        let operation:Capture.AcceptedOperation
    }
    struct Issues:OptionSet,Sendable {
        let rawValue:UInt32
        static let beginRefused=Self(rawValue:1),stopRefused=Self(rawValue:2)
        static let superseded=Self(rawValue:4),revisionExhausted=Self(rawValue:8)
        static let invalidBinding=Self(rawValue:16),invalidNativeEpoch=Self(rawValue:32)
    }
    struct SessionRecord:Equatable,Sendable {
        let session:Capture.SessionIdentity
        var nativeEpoch:UInt64?,startRevision:UInt64?,stopRevision:UInt64?
        var lastRevision:UInt64=0,incomplete=false,issues:Issues=[]
        // Acceptance disabled only; not proof of quiescence, drainage or close.
        var nativeAcceptanceStopped=false
        var finalEvent:Capture.LifecycleEvent?
    }
    struct Status:Equatable,Sendable {
        let highWaterRevision:UInt64,revisionExhausted:Bool,nativeStopPending:Bool
        let activeSession:Capture.SessionIdentity?,activeEpoch:UInt64?
        let records:[SessionRecord],historyEvicted:Bool
    }
    enum Disposition:Sendable {case ignoredWrongLifetime,ignoredStale,started,stopped,finalized,refused,exhausted}
    struct Transition:Sendable {
        let event:Capture.LifecycleEvent,disposition:Disposition
        // Exact affected old lease survives bounded-history eviction during a
        // newer start. Caller owns drain/file state; eviction proves nothing.
        let previousNative:SessionRecord?,eventRecord:SessionRecord?,snapshot:Status
    }
    struct StopRetry:Sendable {
        let session:Capture.SessionIdentity,nativeEpoch:UInt64,matched:Bool,acceptanceStopped:Bool
        let record:SessionRecord?,snapshot:Status
    }
    private struct Active {
        let session:Capture.SessionIdentity,epoch:UInt64,startRevision:UInt64
        var acceptsOperations=true
    }
    let recorderLifetime:UUID
    private let native:NativeOperations,lock=NSLock()
    private var highWater:UInt64=0,exhausted=false,active:Active?
    private var records=[SessionRecord](),historyEvicted=false
    private static let historyLimit=8
    init(recorderLifetime:UUID,native:NativeOperations) {self.recorderLifetime=recorderLifetime;self.native=native}
    var status:Status {
        lock.lock();defer{lock.unlock()};return snapshotLocked()
    }
    private func snapshotLocked()->Status {
        .init(highWaterRevision:highWater,revisionExhausted:exhausted,
            nativeStopPending:active?.acceptsOperations==false,
            activeSession:active?.acceptsOperations==true ? active?.session:nil,
            activeEpoch:active?.acceptsOperations==true ? active?.epoch:nil,
            records:records,historyEvicted:historyEvicted)
    }
    private func recordIndex(_ session:Capture.SessionIdentity)->Int {
        if let i=records.firstIndex(where:{$0.session==session}) {return i}
        if records.count==Self.historyLimit {
            // Late finalization must not evict a still-active/pending lease.
            let i=records.firstIndex(where:{$0.session != active?.session}) ?? 0
            records.remove(at:i);historyEvicted=true
        }
        records.append(.init(session:session));return records.count-1
    }
    private func disableActive(revision:UInt64,issue:Issues=[],stoppedRecord:inout SessionRecord?)->Bool {
        guard var old=active else{return true}
        old.acceptsOperations=false;active=old
        let i=recordIndex(old.session)
        records[i].stopRevision=max(records[i].stopRevision ?? 0,revision)
        records[i].issues.formUnion(issue)
        if !issue.isEmpty {records[i].incomplete=true}
        guard native.stop(old.epoch) else {
            records[i].issues.insert(.stopRefused);records[i].incomplete=true;stoppedRecord=records[i];return false
        }
        records[i].nativeAcceptanceStopped=true;stoppedRecord=records[i]
        active=nil;return true
    }
    @discardableResult func receive(_ event:Capture.LifecycleEvent)->Transition {
        lock.lock();defer{lock.unlock()}
        var stoppedRecord:SessionRecord?
        func result(_ disposition:Disposition)->Transition {
            .init(event:event,disposition:disposition,previousNative:stoppedRecord,
                eventRecord:records.first{$0.session==event.session},snapshot:snapshotLocked())
        }
        guard event.session.recorderLifetime==recorderLifetime else{return result(.ignoredWrongLifetime)}
        if event.revisionExhausted {
            exhausted=true;highWater=UInt64.max
            _=disableActive(revision:event.revision,issue:.revisionExhausted,stoppedRecord:&stoppedRecord)
            let i=recordIndex(event.session);records[i].incomplete=true;records[i].issues.insert(.revisionExhausted)
            if event.kind == .finalized {records[i].finalEvent=event}
            return result(.exhausted)
        }
        // A late finalization is useful evidence, but cannot change native
        // state or revive/stop a newer lease. Bounded history is not a file.
        if event.revision<=highWater || exhausted {
            if event.kind == .finalized {
                let i=recordIndex(event.session)
                if (records[i].finalEvent?.revision ?? 0)<event.revision {
                    records[i].lastRevision=max(records[i].lastRevision,event.revision)
                    records[i].finalEvent=event;records[i].incomplete = records[i].incomplete || event.incomplete || event.finalization?.complete != true
                }
            }
            return result(.ignoredStale)
        }
        highWater=event.revision
        let priorRecord=records.first(where:{$0.session.sessionID==event.session.sessionID})
        if let priorRecord,priorRecord.session != event.session {
            _=disableActive(revision:event.revision,issue:.invalidBinding,stoppedRecord:&stoppedRecord)
            return result(.refused)
        }
        switch event.kind {
        case .acceptedRecordingStarted:
            guard event.started,event.session.owner != nil,event.session.identity.valid,
                  event.finalization==nil,!event.incomplete else {
                _=disableActive(revision:event.revision,issue:.invalidBinding,stoppedRecord:&stoppedRecord);return result(.refused)
            }
            guard disableActive(revision:event.revision,issue:.superseded,stoppedRecord:&stoppedRecord) else {
                let i=recordIndex(event.session);records[i].startRevision=event.revision;records[i].lastRevision=event.revision
                records[i].issues.formUnion([.beginRefused,.stopRefused]);records[i].incomplete=true
                return result(.refused)
            }
            let i=recordIndex(event.session);records[i].startRevision=event.revision;records[i].lastRevision=event.revision
            guard let epoch=native.begin(event.session),epoch != 0 else {
                records[i].issues.insert(.beginRefused);records[i].incomplete=true;return result(.refused)
            }
            records[i].nativeEpoch=epoch
            if epoch==UInt64.max {
                // The backend may already have activated this returned epoch.
                // Reconcile that exact value only; it can never tag an input.
                records[i].issues.insert(.invalidNativeEpoch);records[i].incomplete=true
                active = .init(session:event.session,epoch:epoch,startRevision:event.revision,acceptsOperations:false)
                var rejectedStop:SessionRecord?
                _=disableActive(revision:event.revision,issue:.invalidNativeEpoch,stoppedRecord:&rejectedStop)
                return result(.refused)
            }
            active = .init(session:event.session,epoch:epoch,startRevision:event.revision)
            return result(.started)
        case .acceptanceStopped,.finalized:
            let issue:Issues=active.map{$0.session==event.session ? []:.superseded} ?? []
            let stopped=disableActive(revision:event.revision,issue:issue,stoppedRecord:&stoppedRecord)
            let i=recordIndex(event.session);records[i].stopRevision=event.revision;records[i].lastRevision=event.revision
            records[i].incomplete = records[i].incomplete || event.incomplete
            if event.kind == .finalized {
                records[i].finalEvent=event;records[i].incomplete = records[i].incomplete || event.finalization?.complete != true
                return result(stopped ? .finalized:.refused)
            }
            return result(stopped ? .stopped:.refused)
        }
    }
    // Collector administration only, never invoked from an operation token.
    // A retry cannot stop a newer/unrelated epoch or admit another session.
    func retryStop(session:Capture.SessionIdentity,nativeEpoch:UInt64)->StopRetry {
        lock.lock();defer{lock.unlock()}
        func result(_ matched:Bool,_ stopped:Bool,_ record:SessionRecord?)->StopRetry {
            .init(session:session,nativeEpoch:nativeEpoch,matched:matched,acceptanceStopped:stopped,
                  record:record,snapshot:snapshotLocked())
        }
        guard session.recorderLifetime==recorderLifetime,nativeEpoch>0 else{return result(false,false,nil)}
        if let active,active.session==session,active.epoch==nativeEpoch,!active.acceptsOperations {
            var record:SessionRecord?
            let revision=records.first{$0.session==session}?.stopRevision ?? highWater
            let stopped=disableActive(revision:revision,stoppedRecord:&record)
            return result(true,stopped,record)
        }
        // Idempotent acknowledgement of retained completed stop only. An
        // evicted/missing record is never substituted with a global epoch.
        if let record=records.first(where:{$0.session==session && $0.nativeEpoch==nativeEpoch}),record.nativeAcceptanceStopped {
            return result(true,true,record)
        }
        return result(false,false,nil)
    }
    func lease(for operation:Capture.AcceptedOperation)->Lease? {
        lock.lock();defer{lock.unlock()}
        guard !exhausted,let active,active.acceptsOperations,active.epoch>0,active.epoch<UInt64.max,
              operation.sessionID==active.session.sessionID,operation.owner==active.session.owner,
              operation.identity==active.session.identity,operation.sequence>0,(0...1).contains(operation.hand) else{return nil}
        return .init(recorderLifetime:recorderLifetime,nativeEpoch:active.epoch,startRevision:active.startRevision,operation:operation)
    }
}
