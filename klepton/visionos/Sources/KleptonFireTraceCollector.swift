import Foundation
import CryptoKit
import Darwin

// Native firing observations paired with an explicitly armed recognizer trace.
// This collector never changes controls, starts from an operation token, or
// claims that a true Fire query is a shot. Backend payloads are explicit JSON,
// never native struct bytes/padding.
final class KleptonFireTraceCollector:@unchecked Sendable {
    typealias Capture=KleptonPewTraceCapture
    typealias Session=KleptonFireTraceSession
    struct NativeIdentity:Codable,Equatable,Sendable {
        let encoderSchema:String
        var nativeSourceSHA256:String?,nativeKitSHA256:String?,nativeBuildSHA256:String?,nativeProvenanceSHA256:String?
    }
    struct NativeConfigMetadata:Codable,Equatable,Sendable {
        let schema,flags,runtimeToken,lastEvaluationReferenceStatus,identityStatus,identityFlags:UInt32
        let generation,lastEvaluationEpoch,lastEvaluationID,identityGeneration:UInt64
        let runtimeInitialized:Bool
    }
    struct NativeEvent:Sendable {
        let epoch,id:UInt64
        let kind,flags:UInt32
        let configGeneration:UInt64
        let payload:Data
        let config:NativeConfigMetadata?
        init(epoch:UInt64,id:UInt64,kind:UInt32,flags:UInt32,configGeneration:UInt64,payload:Data,config:NativeConfigMetadata?=nil) {
            self.epoch=epoch;self.id=id;self.kind=kind;self.flags=flags;self.configGeneration=configGeneration;self.payload=payload;self.config=config
        }
    }
    struct NativeStatus:Codable,Equatable,Sendable {
        let schema:UInt32
        let epoch,reserved,accepted,dropped,reservationDropped,inflight,queued,counterLimit:UInt64
        let active,quiescent,drained,closed:Bool
    }
    enum NativeFailure:String,Codable,Sendable {case unavailable,wrongEpoch,invalidStatus,invalidEvent,encodingFailed}
    enum EventRead:Sendable {case event(NativeEvent),empty,busy,failure(NativeFailure)}
    enum StatusRead:Sendable {case status(NativeStatus),busy,failure(NativeFailure)}
    struct Backend:Sendable {
        let identity:NativeIdentity
        let begin:@Sendable (Capture.SessionIdentity)->UInt64?
        let stop:@Sendable (UInt64)->Bool
        let status:@Sendable (UInt64)->StatusRead
        let read:@Sendable (UInt64)->EventRead
        let close:@Sendable (UInt64)->Bool
        // Called only on the control executor, never inside adapter begin.
        let snapshot:@Sendable (UInt64)->UInt64
    }
    enum ProducerIssue:String,Codable,Sendable {
        case chronologyInvalid,refusedReference,leaseExpired,commitRefused,nativeAppendNotReserved,nativeAppendInvalid
    }
    struct ProducerTicket:Sendable {
        let session:Capture.SessionIdentity
        let epoch,startRevision,id:UInt64
        fileprivate init(session:Capture.SessionIdentity,epoch:UInt64,startRevision:UInt64,id:UInt64) {
            self.session=session;self.epoch=epoch;self.startRevision=startRevision;self.id=id
        }
    }

    struct Limits:Sendable {
        var sessions=4,pendingEvents=64,events=20000,eventBytes=65536
        var fileBytes=32*1024*1024,directoryBytes=128*1024*1024,files=8,producerTickets=128
        var duration:Double=30,drainGrace:Double=5,cleanupDuration:Double=30
        var readsPerTick=16
    }
    struct IOHooks:Sendable {
        var beforeOpen:(@Sendable ()->Void)?
        var write:(@Sendable (FileHandle,Data)throws->Void)?
        var synchronize:(@Sendable (FileHandle)throws->Void)?
        var beforeRecognizerHash:(@Sendable ()->Void)?
    }
    enum Fault:String,Codable,Sendable {
        case beginRefused,identityInvalid,identityMismatch,lifecycleIncomplete,startNotObserved
        case lifecycleLimit,pendingLimit,eventLimit,eventTooLarge,invalidEvent,duplicateEvent,nativeFailure,nativeLoss
        case snapshotRefused,configurationTruncated,generationExhausted,writeFailure,storageLimit,fileLimit
        case durationLimit,drainTimeout,clockInvalid,footerRepairFailed,producerLimit,producerTicketInvalid,producerRefused
        case recognizerMissing,recognizerIdentity,recognizerIntegrity
    }
    struct RecognizerBinding:Codable,Sendable {
        let sha256:String,bytes:UInt64,headerVerified:Bool,footerVerified:Bool
    }
    struct Outcome:Sendable {
        let session:Capture.SessionIdentity,epoch:UInt64?,url:URL?
        let observationalComplete:Bool,replayEligible:Bool
        let faults:[String],producerIssues:[String],producerPending:Int
        let nativeInactive:Bool,nativeQuiescent:Bool,nativeDrained:Bool,nativeClosed:Bool
        let recognizer:RecognizerBinding?
    }
    struct CleanupState:Sendable {
        let session:Capture.SessionIdentity,epoch:UInt64,exhausted:Bool
    }
    struct Status:Sendable {
        let contexts:Int,pendingNative:Int,pendingIO:Int,producerPending:Int,cleanupPending:Int,cleanupExhausted:Int
        let hasCapacity:Bool,refusedSessions:UInt64
        let outcomes:[Outcome],cleanup:[CleanupState]
    }
    private struct FinalSnapshot {
        let binding:Capture.SessionIdentity,epoch:UInt64?,startRevision:UInt64?,stopRevision:UInt64?
        let lifecycle:Capture.LifecycleEvent?,native:NativeStatus?,nativeClosed:Bool
        let faults:[String],producerIssues:[String],pendingProducers:Int
        let eventsRead:Int,droppedIO:Int,identityIncomplete:Bool,snapshotID:UInt64?
    }
    private final class Context:@unchecked Sendable {
        let binding:Capture.SessionIdentity
        var epoch:UInt64?,startRevision:UInt64?,stopRevision:UInt64?
        var createdAt:Double?,stopAt:Double?,accepting=false,stopRequested=false,nativeStopped=false,nativeClosed=false
        var nativeStatus:NativeStatus?,finalized:Capture.LifecycleEvent?,snapshotRequested=false,snapshotID:UInt64?
        var lifecycleRows=[Capture.LifecycleEvent](),lifecycleSeen=[Capture.LifecycleEvent]()
        var faults=Set<Fault>(),producerIssues=Set<ProducerIssue>(),producerIDs=Set<UInt64>()
        var seenIDs=Set<UInt64>(),eventsRead=0,droppedIO=0,identityIncomplete=false
        var ring:[NativeEvent?],head=0,tail=0,pending=0,headerTaken=false,ioScheduled=false
        var finishReady=false,ioFinished=false,retired=false,cleanupExhausted=false
        var cleanupRemaining=0,nextCleanup=DispatchTime.distantFuture
        // Accessed on IO executor only below.
        var file:FileHandle?,partialURL:URL?,bytes=0,written=0,lifecycleWritten=0,lastGoodOffset:UInt64=0,ioFailed=false
        init(_ binding:Capture.SessionIdentity,capacity:Int) {self.binding=binding;ring = .init(repeating:nil,count:capacity)}
    }
    private final class Core:@unchecked Sendable {
        let lock=NSLock(),backend:Backend,limits:Limits
        var contexts=[Context](),outcomes=[Outcome](),refused:UInt64=0,nextTicket:UInt64=0
        var controlScheduled=false
        init(backend:Backend,limits:Limits){self.backend=backend;self.limits=limits}
        func find(_ binding:Capture.SessionIdentity)->Context? {contexts.first{$0.binding==binding}}
        func ensure(_ binding:Capture.SessionIdentity)->Context? {
            if let c=find(binding){return c}
            guard contexts.count<limits.sessions else{if refused<UInt64.max{refused+=1};return nil}
            let c=Context(binding,capacity:limits.pendingEvents);contexts.append(c);return c
        }
        func begin(_ binding:Capture.SessionIdentity)->UInt64? {
            lock.lock();defer{lock.unlock()}
            guard let c=ensure(binding) else{return nil}
            guard c.epoch==nil,!c.retired else{return nil}
            let identity=backend.identity
            let hashes=[identity.nativeSourceSHA256,identity.nativeKitSHA256,identity.nativeBuildSHA256,identity.nativeProvenanceSHA256]
            let valid=identity.encoderSchema=="klepton_fire_native_explicit_v1" && hashes.compactMap{$0}.allSatisfy(Self.digest)
            guard valid else{c.faults.insert(.identityInvalid);return nil}
            guard let epoch=backend.begin(binding),epoch != 0 else{c.faults.insert(.beginRefused);return nil}
            c.epoch=epoch;c.accepting=epoch>0 && epoch<UInt64.max
            return epoch
        }
        static func digest(_ v:String)->Bool {v.utf8.count==64 && v.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}}
        func stop(_ epoch:UInt64)->Bool {
            lock.lock()
            guard let c=contexts.first(where:{$0.epoch==epoch}) else{lock.unlock();return false}
            c.accepting=false;c.stopRequested=true
            if c.nativeClosed || c.nativeStopped {lock.unlock();return true}
            lock.unlock()
            let stopped=backend.stop(epoch)
            lock.lock();if stopped{c.nativeStopped=true};lock.unlock();return stopped
        }
    }
    private enum Work {case header, lifecycle(Capture.LifecycleEvent),event(NativeEvent),finish(FinalSnapshot)}
    let session:Session
    private let core:Core,directory:URL,recognizerDirectory:URL,clock:@Sendable ()->Double,hooks:IOHooks
    private let control=DispatchQueue(label:"local.fire-companion.control",qos:.utility)
    private let io=DispatchQueue(label:"local.fire-companion.io",qos:.utility)
    private let timer:DispatchSourceTimer
    // IO executor only: reserve future growth of every still-open sidecar.
    private var openBudgets=[String:Context]()
    private static let footerReserve=16384
    init(recorderLifetime:UUID,directory:URL,recognizerDirectory:URL,backend:Backend,limits:Limits = .init(),
         clock:@escaping @Sendable ()->Double={ProcessInfo.processInfo.systemUptime},ioHooks:IOHooks = .init()) {
        precondition((1...8).contains(limits.sessions) && (1...256).contains(limits.pendingEvents))
        precondition((1...100000).contains(limits.events) && (1024...65536).contains(limits.eventBytes))
        precondition((32768...64*1024*1024).contains(limits.fileBytes) && limits.directoryBytes>=limits.fileBytes && limits.directoryBytes<=512*1024*1024)
        precondition((1...32).contains(limits.files) && (1...256).contains(limits.producerTickets) && (1...64).contains(limits.readsPerTick))
        precondition(limits.duration.isFinite && limits.duration>0 && limits.duration<=30 && limits.drainGrace.isFinite && limits.drainGrace>0 && limits.drainGrace<=10)
        precondition(limits.cleanupDuration.isFinite && limits.cleanupDuration>0 && limits.cleanupDuration<=60)
        let c=Core(backend:backend,limits:limits);core=c
        session=Session(recorderLifetime:recorderLifetime,native:.init(begin:{c.begin($0)},stop:{c.stop($0)}))
        self.directory=directory;self.recognizerDirectory=recognizerDirectory;self.clock=clock;hooks=ioHooks
        timer=DispatchSource.makeTimerSource(queue:control)
        timer.setEventHandler{[weak self] in self?.pump()};timer.schedule(deadline:.distantFuture);timer.resume()
    }
    deinit{timer.cancel()}
    // A status value may outlive the lock while the history grows. Allocate
    // a separate outer buffer rather than exposing mutable history storage
    // through an optimized copy-on-write temporary (caught by TSan).
    private static func detached<Element>(_ values:[Element])->[Element] {
        // A zero-capacity unsafe initializer shares the runtime empty buffer;
        // avoid writing its initialized count while other threads read it.
        guard !values.isEmpty else{return []}
        return Array(unsafeUninitializedCapacity:values.count) {buffer,count in
            for i in values.indices {buffer.baseAddress!.advanced(by:i).initialize(to:values[i])}
            count=values.count
        }
    }
    var status:Status {
        core.lock.lock();defer{core.lock.unlock()}
        return .init(contexts:core.contexts.count,pendingNative:core.contexts.filter{!$0.nativeClosed && $0.epoch != nil}.count,
                     pendingIO:core.contexts.filter{!$0.ioFinished}.count,producerPending:core.contexts.reduce(0){$0+$1.producerIDs.count},
                     cleanupPending:core.contexts.filter{$0.retired && !$0.nativeClosed && !$0.cleanupExhausted}.count,
                     cleanupExhausted:core.contexts.filter{$0.retired && !$0.nativeClosed && $0.cleanupExhausted}.count,hasCapacity:core.contexts.count<core.limits.sessions,
                     refusedSessions:core.refused,outcomes:Self.detached(core.outcomes),
                     cleanup:core.contexts.compactMap{c in guard c.retired,!c.nativeClosed,let epoch=c.epoch else{return nil};return .init(session:c.binding,epoch:epoch,exhausted:c.cleanupExhausted)})
    }
    func receive(_ event:Capture.LifecycleEvent) {
        let transition=session.receive(event)
        guard event.session.recorderLifetime==session.recorderLifetime else{return}
        let now=clock()
        core.lock.lock()
        if let previous=transition.previousNative,let c=core.find(previous.session) {merge(previous,into:c)}
        let mayCreate=event.started && transition.disposition != .ignoredStale && transition.disposition != .ignoredWrongLifetime
        if let c=core.find(event.session) ?? (mayCreate ? core.ensure(event.session):nil) {
            if !c.finishReady && !c.lifecycleSeen.contains(event) {
                if c.lifecycleSeen.count<16 {c.lifecycleSeen.append(event);c.lifecycleRows.append(event)}
                else {c.faults.insert(.lifecycleLimit);c.accepting=false;c.stopRequested=true}
            }
            if c.createdAt==nil{c.createdAt=now}
            if let record=transition.eventRecord{merge(record,into:c)}
            if event.kind == .finalized,(c.finalized?.revision ?? 0)<event.revision {c.finalized=event}
            if event.incomplete || event.revisionExhausted{c.faults.insert(.lifecycleIncomplete)}
            if event.kind != .acceptedRecordingStarted {c.accepting=false;c.stopRequested=true;c.stopRevision=max(c.stopRevision ?? 0,event.revision)}
            if c.epoch==nil && event.kind != .acceptedRecordingStarted {c.faults.insert(.startNotObserved)}
            if !now.isFinite{c.faults.insert(.clockInvalid);c.accepting=false;c.stopRequested=true}
        }
        core.lock.unlock();wake()
    }
    private func merge(_ record:Session.SessionRecord,into c:Context) {
        if let epoch=record.nativeEpoch,c.epoch != epoch{c.faults.insert(.identityMismatch);c.accepting=false;c.stopRequested=true}
        c.startRevision=record.startRevision ?? c.startRevision;c.stopRevision=record.stopRevision ?? c.stopRevision
        if record.nativeAcceptanceStopped {c.nativeStopped=true;c.accepting=false;c.stopRequested=true}
        if record.incomplete {c.faults.insert(.lifecycleIncomplete);c.accepting=false;c.stopRequested=true}
        if let final=record.finalEvent,(c.finalized?.revision ?? 0)<final.revision{c.finalized=final}
    }
    func beginProducer(session binding:Capture.SessionIdentity,epoch:UInt64,startRevision:UInt64)->ProducerTicket? {
        core.lock.lock();defer{core.lock.unlock()}
        guard let c=core.find(binding),c.epoch==epoch,c.startRevision==startRevision,c.accepting,!c.finishReady,!c.retired else{return nil}
        guard c.producerIDs.count<core.limits.producerTickets,core.nextTicket<UInt64.max else {
            c.faults.insert(.producerLimit);c.accepting=false;c.stopRequested=true;wakeLocked();return nil
        }
        core.nextTicket+=1;let id=core.nextTicket;c.producerIDs.insert(id)
        return .init(session:binding,epoch:epoch,startRevision:startRevision,id:id)
    }
    func endProducer(_ ticket:ProducerTicket,issue:ProducerIssue?) {
        core.lock.lock()
        guard let c=core.find(ticket.session),c.epoch==ticket.epoch,c.startRevision==ticket.startRevision else{core.lock.unlock();return}
        if c.producerIDs.remove(ticket.id)==nil{c.faults.insert(.producerTicketInvalid);c.accepting=false;c.stopRequested=true}
        if let issue{c.producerIssues.insert(issue);c.faults.insert(.producerRefused);c.accepting=false;c.stopRequested=true}
        core.lock.unlock();wake()
    }
    func reportFailure(session binding:Capture.SessionIdentity,epoch:UInt64,issue:ProducerIssue) {
        core.lock.lock()
        if let c=core.find(binding),c.epoch==epoch,!c.ioFinished {
            c.producerIssues.insert(issue);c.faults.insert(.producerRefused);c.accepting=false;c.stopRequested=true
        }
        core.lock.unlock();wake()
    }
    // Bounded administrative retry only; never reopens admission or edits an
    // already-finalized incomplete artifact. Exact old epoch cannot touch new.
    @discardableResult func retryCleanup(session binding:Capture.SessionIdentity,epoch:UInt64)->Bool {
        core.lock.lock();defer{core.lock.unlock()}
        guard let c=core.find(binding),c.epoch==epoch,c.retired,!c.nativeClosed else{return false}
        c.cleanupRemaining=max(c.cleanupRemaining,1);c.cleanupExhausted=false;c.nextCleanup = .now();wakeLocked();return true
    }
    private func wakeLocked() {
        guard !core.controlScheduled else{return};core.controlScheduled=true
        control.async{[weak self] in self?.pump()}
    }
    private func wake(){core.lock.lock();wakeLocked();core.lock.unlock()}
    private func fault(_ c:Context,_ fault:Fault) {
        // Existing control tick handles the fault; never self-enqueue a busy
        // retry loop from a failing backend read/status call.
        core.lock.lock();c.faults.insert(fault);c.accepting=false;c.stopRequested=true;core.lock.unlock()
    }
    private func valid(_ s:NativeStatus,epoch:UInt64)->Bool {
        s.schema==1 && s.epoch==epoch && s.accepted<=s.reserved && s.queued<=s.accepted
            && (!s.quiescent || (!s.active && s.inflight==0)) && (!s.drained || (s.quiescent && s.queued==0))
            && (!s.closed || s.drained)
    }
    private func pump() {
        let now=clock()
        core.lock.lock();core.controlScheduled=false;let contexts=Self.detached(core.contexts);core.lock.unlock()
        for c in contexts {
            core.lock.lock()
            let retired=c.retired,alreadyClosed=c.nativeClosed,epoch=c.epoch
            if c.createdAt==nil{c.createdAt=now}
            if !now.isFinite || (c.createdAt.map{now<$0} ?? false) {c.faults.insert(.clockInvalid);c.stopRequested=true;c.accepting=false}
            if let start=c.createdAt,now-start>=core.limits.duration,!c.stopRequested {c.faults.insert(.durationLimit);c.stopRequested=true;c.accepting=false}
            if c.stopRequested && c.stopAt==nil{c.stopAt=now}
            let wantsStop=c.stopRequested,timedOut=c.stopAt.map{!now.isFinite || now-$0>=core.limits.drainGrace} ?? false
            let needsSnapshot=epoch != nil && !c.snapshotRequested && !wantsStop
            if needsSnapshot{c.snapshotRequested=true}
            if retired && !alreadyClosed {
                if c.cleanupRemaining==0 {c.cleanupExhausted=true;core.lock.unlock();continue}
                if DispatchTime.now().uptimeNanoseconds<c.nextCleanup.uptimeNanoseconds {core.lock.unlock();continue}
                c.cleanupRemaining-=1;c.nextCleanup = .now()+0.25
            }
            core.lock.unlock()
            if retired && alreadyClosed {continue}
            if let epoch {
                if wantsStop {
                    // Exact adapter retry if pending there; direct stop also
                    // handles collector-only faults without changing Pew state.
                    _=session.retryStop(session:c.binding,nativeEpoch:epoch)
                    _=core.stop(epoch)
                }
                if needsSnapshot {
                    let id=core.backend.snapshot(epoch)
                    core.lock.lock();c.snapshotID=id==0 ? nil:id;core.lock.unlock()
                    if id==0{fault(c,.snapshotRefused)}
                }
                core.lock.lock();let closed=c.nativeClosed;core.lock.unlock()
                if !closed {
                    readBatch: for _ in 0..<core.limits.readsPerTick {
                        switch core.backend.read(epoch) {
                        case .event(let event):consume(event,for:c,epoch:epoch)
                        case .empty,.busy:break readBatch
                        case .failure: fault(c,.nativeFailure);break readBatch
                        }
                    }
                    switch core.backend.status(epoch) {
                    case .status(let status):
                        if valid(status,epoch:epoch) {
                            core.lock.lock();c.nativeStatus=status
                            if status.dropped>0 || status.reservationDropped>0 || status.counterLimit>0{c.faults.insert(.nativeLoss);c.accepting=false;c.stopRequested=true}
                            let producers=c.producerIDs.count,requested=c.stopRequested;core.lock.unlock()
                            if requested && status.drained && (producers==0 || timedOut),core.backend.close(epoch) {
                                core.lock.lock();c.nativeClosed=true;c.nativeStopped=true;core.lock.unlock()
                            }
                        } else {fault(c,.nativeFailure)}
                    case .busy:break
                    case .failure:fault(c,.nativeFailure)
                    }
                }
            }
            core.lock.lock()
            if epoch==nil && c.stopRequested {c.nativeClosed=true}
            if timedOut && !c.retired {
                c.faults.insert(.drainTimeout);c.accepting=false;c.finishReady=true;c.retired=true
                c.cleanupRemaining=max(1,Int(ceil(core.limits.cleanupDuration/0.25)));c.nextCleanup = .now()+0.25
            }
            if c.retired && !c.nativeClosed && c.cleanupRemaining==0{c.cleanupExhausted=true}
            if c.nativeClosed && c.producerIDs.isEmpty && c.finalized != nil {c.finishReady=true;c.retired=true}
            core.lock.unlock()
        }
        scheduleIO()
        core.lock.lock()
        core.contexts.removeAll{$0.ioFinished && $0.nativeClosed && $0.producerIDs.isEmpty && $0.finalized != nil}
        let polling=core.contexts.contains{!$0.retired}
        let cleanup=core.contexts.contains{$0.retired && !$0.nativeClosed && $0.cleanupRemaining>0}
        core.lock.unlock()
        timer.schedule(deadline:polling ? .now()+0.02:cleanup ? .now()+0.25:.distantFuture)
    }
    private func consume(_ event:NativeEvent,for c:Context,epoch:UInt64) {
        guard event.epoch==epoch,event.id>0,event.id<UInt64.max,(1...4).contains(event.kind),event.payload.count<=core.limits.eventBytes,
              let object=try? JSONSerialization.jsonObject(with:event.payload),object is [String:Any] else {fault(c,.invalidEvent);return}
        if let config=event.config {
            guard event.kind==3,config.schema==1,config.generation==event.configGeneration,
                  config.lastEvaluationReferenceStatus<=2,config.identityStatus<=4 else{fault(c,.identityInvalid);return}
            if config.identityStatus==3 || config.identityStatus==4 {fault(c,.identityInvalid)}
            if config.identityStatus==2 && (config.identityGeneration != config.generation || config.identityFlags&1==0 || config.identityFlags&8==0 || config.identityFlags&6==0) {fault(c,.identityInvalid)}
        }
        core.lock.lock();defer{core.lock.unlock()}
        guard !c.finishReady else{c.droppedIO+=1;return}
        c.eventsRead+=1
        if c.eventsRead>core.limits.events{c.faults.insert(.eventLimit);c.droppedIO+=1;c.accepting=false;c.stopRequested=true;return}
        guard c.seenIDs.insert(event.id).inserted else{c.faults.insert(.duplicateEvent);c.droppedIO+=1;c.accepting=false;c.stopRequested=true;return}
        if event.flags&1 != 0{c.identityIncomplete=true}
        if event.flags&2 != 0{c.faults.insert(.configurationTruncated);c.accepting=false;c.stopRequested=true}
        if event.flags&4 != 0{c.faults.insert(.generationExhausted);c.accepting=false;c.stopRequested=true}
        guard c.pending<c.ring.count else{c.faults.insert(.pendingLimit);c.droppedIO+=1;c.accepting=false;c.stopRequested=true;return}
        c.ring[c.tail]=event;c.tail=(c.tail+1)%c.ring.count;c.pending+=1
    }
    private func scheduleIO() {
        core.lock.lock();let ready=core.contexts.filter{!$0.ioScheduled && !$0.ioFinished}
        for c in ready{c.ioScheduled=true};core.lock.unlock()
        for c in ready{io.async{[self] in drainIO(c)}}
    }
    private func nextWork(_ c:Context)->Work? {
        core.lock.lock();defer{core.lock.unlock()}
        if !c.headerTaken{c.headerTaken=true;return .header}
        if !c.lifecycleRows.isEmpty{return .lifecycle(c.lifecycleRows.removeFirst())}
        if c.pending>0 {let event=c.ring[c.head]!;c.ring[c.head]=nil;c.head=(c.head+1)%c.ring.count;c.pending-=1;return .event(event)}
        if c.finishReady {
            return .finish(.init(binding:c.binding,epoch:c.epoch,startRevision:c.startRevision,stopRevision:c.stopRevision,
                lifecycle:c.finalized,native:c.nativeStatus,nativeClosed:c.nativeClosed && c.epoch != nil,
                faults:c.faults.map(\.rawValue).sorted(),producerIssues:c.producerIssues.map(\.rawValue).sorted(),pendingProducers:c.producerIDs.count,
                eventsRead:c.eventsRead,droppedIO:c.droppedIO,identityIncomplete:c.identityIncomplete,snapshotID:c.snapshotID))
        }
        c.ioScheduled=false;return nil
    }
    private func json<T:Encodable>(_ v:T)throws->Any {try JSONSerialization.jsonObject(with:JSONEncoder().encode(v),options:.fragmentsAllowed)}
    private func sessionJSON(_ s:Capture.SessionIdentity)throws->[String:Any] {
        ["recorder_lifetime":s.recorderLifetime.uuidString,"session_id":s.sessionID,"owner":s.owner?.uuidString as Any? ?? NSNull(),
         "recognizer_identity":try json(s.identity),"declared_origin":s.origin.rawValue]
    }
    private func lifecycleJSON(_ event:Capture.LifecycleEvent)throws->[String:Any] {
        let kind:String
        switch event.kind {case .acceptedRecordingStarted:kind="accepted_recording_started";case .acceptanceStopped:kind="acceptance_stopped";case .finalized:kind="finalized"}
        var result:[String:Any] = ["schema":1,"kind":"lifecycle","event":kind,"session":try sessionJSON(event.session),"revision":String(event.revision),
            "revision_exhausted":event.revisionExhausted,"started":event.started,"last_sequence":String(event.lastSequence),
            "last_accepted_sequence":String(event.lastAcceptedSequence),"reason":event.reason?.rawValue as Any? ?? NSNull(),"incomplete":event.incomplete]
        if let final=event.finalization {result["recognizer_final"]=["written":String(final.writtenOperations),"dropped":String(final.droppedOperations),"complete":final.complete,"file":final.savedURL?.lastPathComponent as Any? ?? NSNull()]}
        else{result["recognizer_final"]=NSNull()}
        return result
    }
    private func nativeIdentityJSON()->[String:Any] {
        let i=core.backend.identity
        return ["encoder_schema":i.encoderSchema,"native_source_sha256":i.nativeSourceSHA256 as Any? ?? NSNull(),
                "native_kit_sha256":i.nativeKitSHA256 as Any? ?? NSNull(),"native_build_sha256":i.nativeBuildSHA256 as Any? ?? NSNull(),
                "native_provenance_sha256":i.nativeProvenanceSHA256 as Any? ?? NSNull()]
    }
    private func nativeStatusJSON(_ s:NativeStatus)->[String:Any] {
        ["schema":s.schema,"epoch":String(s.epoch),"reserved":String(s.reserved),"accepted":String(s.accepted),"dropped":String(s.dropped),
         "reservation_dropped":String(s.reservationDropped),"inflight":String(s.inflight),"queued":String(s.queued),"counter_limit":String(s.counterLimit),
         "active":s.active,"quiescent":s.quiescent,"drained":s.drained,"closed":s.closed]
    }
    private func line(_ object:[String:Any])throws->Data {var data=try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys,.withoutEscapingSlashes]);data.append(10);return data}
    private func write(_ data:Data,_ c:Context)throws {
        guard let file=c.file else{throw CocoaError(.fileWriteUnknown)}
        if let write=hooks.write{try write(file,data)}else{try file.write(contentsOf:data)}
        c.bytes+=data.count;c.lastGoodOffset=try file.offset()
    }
    private func sync(_ file:FileHandle)throws {if let sync=hooks.synchronize{try sync(file)}else{try file.synchronize()}}
    private func openFile(_ c:Context)throws {
        hooks.beforeOpen?()
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        guard let entries=FileManager.default.enumerator(at:directory,includingPropertiesForKeys:[.isRegularFileKey,.fileSizeKey],options:.skipsSubdirectoryDescendants) else{throw CocoaError(.fileReadUnknown)}
        var total=0,files=0,visited=0
        while let url=entries.nextObject() as? URL {
            visited+=1;guard visited<=64 else{throw Fault.storageLimit}
            let values=try url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
            if values.isRegularFile==true {let size=values.fileSize ?? core.limits.directoryBytes
                guard size>=0,size<=core.limits.directoryBytes-total else{throw Fault.storageLimit};total+=size;files+=1}
        }
        var remaining=0
        for existing in openBudgets.values {
            let growth=max(0,core.limits.fileBytes-min(existing.bytes,core.limits.fileBytes))
            guard growth<=core.limits.directoryBytes-remaining else{throw Fault.storageLimit};remaining+=growth
        }
        guard files<core.limits.files,total<=core.limits.directoryBytes-remaining,
              core.limits.fileBytes<=core.limits.directoryBytes-total-remaining else{throw Fault.storageLimit}
        let url=directory.appendingPathComponent(c.binding.sessionID+".fire.partial")
        let fd=Darwin.open(url.path,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC,S_IRUSR|S_IWUSR)
        guard fd>=0 else{throw CocoaError(.fileWriteUnknown)}
        c.partialURL=url;c.file=FileHandle(fileDescriptor:fd,closeOnDealloc:true);openBudgets[c.binding.sessionID]=c
        core.lock.lock();let epoch=c.epoch;core.lock.unlock()
        let header=try line(["schema":1,"kind":"header","boundary":"firing_publication_evaluation_query_only", "session":try sessionJSON(c.binding),
                            "native_epoch":epoch.map{String($0)} as Any? ?? NSNull(),"native_identity":nativeIdentityJSON(),
                            "native_payload_encoding":"base64-json","runtime_identity_qualification":"unqualified","replay_eligible":false])
        guard header.count<=core.limits.fileBytes-Self.footerReserve else{throw Fault.fileLimit}
        try write(header,c)
    }
    private func drainIO(_ c:Context) {
        while let work=nextWork(c) {
            do {
                switch work {
                case .header:try openFile(c)
                case .lifecycle(let event):
                    if c.ioFailed{continue}
                    let data=try line(lifecycleJSON(event))
                    guard data.count<=core.limits.fileBytes-Self.footerReserve-c.bytes else{throw Fault.fileLimit}
                    try write(data,c);c.lifecycleWritten+=1
                case .event(let event):
                    if c.ioFailed{continue}
                    let data=try line(["schema":1,"kind":"native_event","epoch":String(event.epoch),"id":String(event.id),"event_kind":event.kind,
                                       "flags":event.flags,"config_generation":String(event.configGeneration),"payload_encoding":"base64-json",
                                       "payload":event.payload.base64EncodedString(),"payload_sha256":Self.sha(event.payload)])
                    guard data.count<=core.limits.fileBytes-Self.footerReserve-c.bytes else{throw Fault.fileLimit}
                    try write(data,c);c.written+=1
                case .finish(let snapshot):finishFile(c,snapshot);return
                }
            } catch let failure as Fault {c.ioFailed=true;fault(c,failure)}
              catch {c.ioFailed=true;fault(c,.writeFailure)}
        }
    }
    private static func sha(_ data:Data)->String {SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}
    private func recognizerBinding(_ snapshot:FinalSnapshot)throws->RecognizerBinding {
        hooks.beforeRecognizerHash?()
        guard let event=snapshot.lifecycle,let result=event.finalization,let url=result.savedURL else{throw Fault.recognizerMissing}
        let expectedDirectory=recognizerDirectory.standardizedFileURL.resolvingSymlinksInPath().path
        guard url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().path==expectedDirectory,
              [snapshot.binding.sessionID+".pew.jsonl",snapshot.binding.sessionID+".pew.incomplete.jsonl",snapshot.binding.sessionID+".pew.partial"].contains(url.lastPathComponent) else{throw Fault.recognizerIdentity}
        let fd=Darwin.open(url.path,O_RDONLY|O_CLOEXEC|O_NOFOLLOW);guard fd>=0 else{throw Fault.recognizerMissing}
        let file=FileHandle(fileDescriptor:fd,closeOnDealloc:true);defer{try? file.close()}
        var before=stat();guard fstat(fd,&before)==0,(before.st_mode&S_IFMT)==S_IFREG,before.st_size>=0,before.st_size<=64*1024*1024 else{throw Fault.recognizerIntegrity}
        var digest=SHA256(),buffer=Data(),header:KleptonPewTrace.Header?,footer:KleptonPewTrace.Footer?,operations:UInt64=0,bytes:UInt64=0
        while let chunk=try file.read(upToCount:65536),!chunk.isEmpty {
            digest.update(data:chunk);bytes+=UInt64(chunk.count);buffer.append(chunk)
            while let end=buffer.firstIndex(of:10) {
                let row=Data(buffer[..<end]);buffer.removeSubrange(...end)
                guard row.count<=65536,footer==nil else{throw Fault.recognizerIntegrity}
                switch try JSONDecoder().decode(KleptonPewTrace.Record.self,from:row) {
                case .header(let h):guard header==nil,operations==0 else{throw Fault.recognizerIntegrity};header=h
                case .operation(let op):
                    guard let h=header,op.hasBoundedCaptureShape,op.sequence==operations+1,
                          op.update.map({$0.sample.inputSchema==h.inputSchema}) ?? true else{throw Fault.recognizerIntegrity}
                    operations+=1
                case .gap:guard header != nil else{throw Fault.recognizerIntegrity}
                case .footer(let f):footer=f
                }
            }
            guard buffer.count<=65536 else{throw Fault.recognizerIntegrity}
        }
        var after=stat(),path=stat()
        guard buffer.isEmpty,bytes==UInt64(before.st_size),fstat(fd,&after)==0,lstat(url.path,&path)==0,
              before.st_ino==after.st_ino,before.st_dev==after.st_dev,before.st_size==after.st_size,
              before.st_mtimespec.tv_sec==after.st_mtimespec.tv_sec,before.st_mtimespec.tv_nsec==after.st_mtimespec.tv_nsec,
              path.st_ino==after.st_ino,path.st_dev==after.st_dev else{throw Fault.recognizerIntegrity}
        let headerOK=header?.identity==snapshot.binding.identity && header?.origin==snapshot.binding.origin
            && header?.boundary=="pew_update_reset_only" && header?.clockDomain=="CACurrentMediaTime_original_ieee754_bits" && header?.initialStates.count==2
        let footerOK=footer?.lastSequence==event.lastSequence && footer?.operationCount==result.writtenOperations
            && footer?.droppedOperations==result.droppedOperations && footer?.complete==result.complete && operations==result.writtenOperations
        guard headerOK,footerOK else{throw Fault.recognizerIdentity}
        return .init(sha256:digest.finalize().map{String(format:"%02x",$0)}.joined(),bytes:bytes,headerVerified:headerOK,footerVerified:footerOK)
    }
    private func repairPartial(_ c:Context,identity:stat,offset:UInt64,data:Data)->Bool {
        guard let partial=c.partialURL,data.count<=Self.footerReserve else{return false}
        let fd=Darwin.open(partial.path,O_WRONLY|O_CLOEXEC|O_NOFOLLOW)
        guard fd>=0 else{return false}
        let repair=FileHandle(fileDescriptor:fd,closeOnDealloc:true);defer{try? repair.close()}
        var opened=stat(),named=stat()
        guard fstat(fd,&opened)==0,lstat(partial.path,&named)==0,(opened.st_mode&S_IFMT)==S_IFREG,
              opened.st_ino==identity.st_ino,opened.st_dev==identity.st_dev,
              named.st_ino==opened.st_ino,named.st_dev==opened.st_dev,
              opened.st_size>=0,offset<=UInt64(opened.st_size),offset<=UInt64(core.limits.fileBytes),
              UInt64(data.count)<=UInt64(core.limits.fileBytes)-offset else{return false}
        do {
            // Remove a formerly-true footer before any replacement write. The
            // file remains .partial if repair/sync fails, never a valid result.
            try repair.truncate(atOffset:offset);try repair.seek(toOffset:offset)
            try repair.write(contentsOf:data);try repair.synchronize();return true
        }catch{return false}
    }
    private func finishFile(_ c:Context,_ snapshot:FinalSnapshot) {
        var faults=Set(snapshot.faults),recognizer:RecognizerBinding?
        do{recognizer=try recognizerBinding(snapshot)}catch let f as Fault{faults.insert(f.rawValue)}catch{faults.insert(Fault.recognizerIntegrity.rawValue)}
        let n=snapshot.native
        let nativeComplete=snapshot.epoch != nil && snapshot.nativeClosed && n?.active==false && n?.quiescent==true && n?.drained==true
            && n?.inflight==0 && n?.queued==0 && n?.dropped==0 && n?.reservationDropped==0 && n?.counterLimit==0
            && n?.accepted==UInt64(snapshot.eventsRead) && n?.reserved==n?.accepted
        let recorderComplete=snapshot.lifecycle?.finalization?.complete==true && snapshot.lifecycle?.incomplete==false && recognizer != nil
        var complete=nativeComplete && recorderComplete && snapshot.pendingProducers==0 && snapshot.droppedIO==0 && c.written==snapshot.eventsRead && faults.isEmpty && snapshot.producerIssues.isEmpty && !c.ioFailed
        var url=c.partialURL
        func footer(_ complete:Bool)throws->Data {
            try line(["schema":1,"kind":"footer","session":try sessionJSON(snapshot.binding),"native_epoch":snapshot.epoch.map{String($0)} as Any? ?? NSNull(),
                      "observational_complete":complete,"runtime_identity_qualification":"unqualified","replay_eligible":false,"replay_ineligible_reasons":["initial_state_and_full_replay_admission_not_implemented"]+(snapshot.identityIncomplete ? ["native_no_complete_identity"]:[]),
                      "native_status":n.map{nativeStatusJSON($0)} as Any? ?? NSNull(),"native_closed":snapshot.nativeClosed,
                      "lifecycle_observations_written":c.lifecycleWritten,"native_events_read":snapshot.eventsRead,"native_events_written":c.written,"io_events_dropped":snapshot.droppedIO,"producer_pending":snapshot.pendingProducers,
                      "faults":faults.sorted(),"producer_issues":snapshot.producerIssues,"recognizer":try recognizer.map{try json($0)} as Any? ?? NSNull(),
                      "recognizer_final_complete":snapshot.lifecycle?.finalization?.complete as Any? ?? NSNull(),"start_revision":snapshot.startRevision.map{String($0)} as Any? ?? NSNull(),
                      "stop_revision":snapshot.stopRevision.map{String($0)} as Any? ?? NSNull(),"initial_config_record_id":snapshot.snapshotID.map{String($0)} as Any? ?? NSNull()])
        }
        if let file=c.file {
            let offset=c.lastGoodOffset
            var identity=stat();let haveIdentity=fstat(file.fileDescriptor,&identity)==0
            do {
                guard haveIdentity else{throw Fault.writeFailure}
                if c.ioFailed{try file.truncate(atOffset:offset);try file.seek(toOffset:offset)}
                try sync(file);let data=try footer(complete)
                guard data.count<=Self.footerReserve,c.bytes+data.count<=core.limits.fileBytes else{throw Fault.fileLimit}
                try write(data,c);try sync(file);try file.close();c.file=nil
                if let partial=c.partialURL {let final=directory.appendingPathComponent(c.binding.sessionID+(complete ? ".fire.jsonl":".fire.incomplete.jsonl"));try FileManager.default.moveItem(at:partial,to:final);url=final}
            }catch {
                complete=false;faults.insert(Fault.writeFailure.rawValue)
                try? file.close();c.file=nil
                // Rename can fail after close. Reopen only our original
                // exclusive partial inode; never overwrite a replacement.
                if !haveIdentity || (try? footer(false)).map({repairPartial(c,identity:identity,offset:offset,data:$0)}) != true {
                    faults.insert(Fault.footerRepairFailed.rawValue)
                }
            }
        }else{complete=false}
        openBudgets.removeValue(forKey:c.binding.sessionID)
        if let candidate=url,!FileManager.default.fileExists(atPath:candidate.path){url=nil;complete=false;faults.insert(Fault.writeFailure.rawValue)}
        let outcome=Outcome(session:snapshot.binding,epoch:snapshot.epoch,url:url,observationalComplete:complete,replayEligible:false,
            faults:faults.sorted(),producerIssues:snapshot.producerIssues,producerPending:snapshot.pendingProducers,
            nativeInactive:n?.active==false,nativeQuiescent:n?.quiescent==true,nativeDrained:n?.drained==true,nativeClosed:snapshot.nativeClosed,recognizer:recognizer)
        core.lock.lock();c.ioFinished=true;core.outcomes.append(outcome);if core.outcomes.count>8{core.outcomes.removeFirst()};core.lock.unlock();wake()
    }
}
extension KleptonFireTraceCollector.Fault:Error {}
