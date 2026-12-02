import Foundation
import Darwin

// Separate explicit opt-in from the wrist-relative HandCapture recorder. This
// stores exact consumed tracking-space hand positions and Pew state locally.
// Nothing here polls tracking, changes controls, or enables capture at launch.
final class KleptonPewTraceCapture:@unchecked Sendable {
    static let shared:KleptonPewTraceCapture = {
        let directory=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("hand-calibration/pew-traces",isDirectory:true)
        #if KL_ALYX_LAUNCHER
        return KleptonPewTraceCapture(directory:directory,origin:.deviceARKit,
            lifecycle:{KleptonFireTraceIntegration.shared.receive($0)})
        #else
        return KleptonPewTraceCapture(directory:directory,origin:.deviceARKit)
        #endif
    }()

    enum FinishReason:String,Sendable {
        case userStopped="user_stopped",immersiveExit="immersive_exit",durationComplete="duration_complete"
        case armedExpired="armed_expired",backpressure,operationLimit="operation_limit",fileLimit="file_limit"
        case storageLimit="storage_limit",invalidRecord="invalid_record",captureClock="capture_clock_changed"
        case writeFailure="write_failure",noOperations="no_operations",producerChanged="producer_changed"
    }
    enum CaptureError:Error {case busy,invalidIdentity,invalidInitialState}
    // Returned only after this exact operation enters the current session's
    // ring. Accepted means queued, not persisted or complete: later IO failure
    // can still leave a partial file or missing suffix. This value is copied
    // under the recorder lock; downstream work runs after the call returns.
    struct AcceptedOperation:Equatable,Sendable {
        let sessionID:String
        let owner:UUID
        let sequence:UInt64
        let hand:Int
        let kind:KleptonPewTrace.Operation.Kind
        let identity:KleptonPewTrace.Identity

        fileprivate init(sessionID:String,owner:UUID,sequence:UInt64,hand:Int,
                         kind:KleptonPewTrace.Operation.Kind,identity:KleptonPewTrace.Identity) {
            self.sessionID=sessionID;self.owner=owner;self.sequence=sequence
            self.hand=hand;self.kind=kind;self.identity=identity
        }
    }
    // Lifecycle observations are copied under lock and delivered synchronously
    // after unlock. Delivery can reorder across threads; revision is authoritative.
    struct SessionIdentity:Equatable,Sendable {
        let recorderLifetime:UUID,sessionID:String,owner:UUID?
        let identity:KleptonPewTrace.Identity,origin:KleptonPewTrace.Origin
    }
    // Recognizer-file result only, independent of native drain/persistence.
    struct Finalization:Equatable,Sendable {
        let writtenOperations:UInt64,droppedOperations:UInt64,complete:Bool
        let savedURL:URL?
    }
    struct LifecycleEvent:Equatable,Sendable {
        enum Kind:Sendable {case acceptedRecordingStarted,acceptanceStopped,finalized}
        let kind:Kind,session:SessionIdentity,revision:UInt64,revisionExhausted:Bool
        let started:Bool,lastSequence:UInt64,lastAcceptedSequence:UInt64
        let reason:FinishReason?,incomplete:Bool,finalization:Finalization?
    }
    let recorderLifetime=UUID()
    struct Limits:Sendable {
        var pendingOperations=64
        var operations=20_000
        var fileBytes=32*1024*1024
        var directoryBytes=128*1024*1024
        var files=8
    }
    // Injection points run exclusively on the IO queue. Default production
    // hooks do nothing; tests can model a stalled/full/failing filesystem.
    struct IOHooks {
        var beforeOpen:(()->Void)?
        var write:((FileHandle,Data)throws->Void)?
        var synchronize:((FileHandle)throws->Void)?
    }
    private final class Session:@unchecked Sendable {
        let id=UUID().uuidString,identity:KleptonPewTrace.Identity,armedAt:Double
        let finished=DispatchGroup()
        var owner:UUID?
        var startedAt:Double?,lastClock:Double?,header:KleptonPewTrace.Header?
        var deadline=DispatchTime.distantFuture
        var ring:[KleptonPewTrace.Operation?],head=0,tail=0,pending=0
        var lastSequence:UInt64=0,lastAcceptedSequence:UInt64=0,terminal:FinishReason?,incomplete=false,drainScheduled=false
        var headerTaken=false
        // IO queue only below; the producer never opens or encodes a file.
        var file:FileHandle?,partialURL:URL?,bytes=0,written:UInt64=0,ioFailed=false
        init(identity:KleptonPewTrace.Identity,armedAt:Double,capacity:Int) {
            self.identity=identity;self.armedAt=armedAt;ring = .init(repeating:nil,count:capacity);finished.enter()
        }
    }
    private enum Work {case header(KleptonPewTrace.Header),operation(KleptonPewTrace.Operation),finish}
    private let directory:URL,duration:Double,limits:Limits,clock:()->Double,hooks:IOHooks
    private let origin:KleptonPewTrace.Origin
    private let lifecycle:((LifecycleEvent)->Void)?
    private var lifecycleRevision:UInt64=0
    private let lock=NSLock(),io=DispatchQueue(label:"local.pew-trace-capture",qos:.utility)
    private let timer:DispatchSourceTimer
    private var session:Session?
    private var message="Shooting recording is off."
    private var savedURL:URL?
    private static let footerReserve=4096,maximumLineBytes=65536

    init(directory:URL,origin:KleptonPewTrace.Origin = .syntheticFixture,duration:Double=30,limits:Limits = .init(),clock:@escaping ()->Double={ProcessInfo.processInfo.systemUptime},
         ioHooks:IOHooks = .init(),lifecycle:((LifecycleEvent)->Void)?=nil) {
        precondition(duration.isFinite && duration>0 && duration<=30)
        precondition((1...256).contains(limits.pendingOperations) && (1...24000).contains(limits.operations))
        precondition((8192...32*1024*1024).contains(limits.fileBytes) && limits.directoryBytes>=limits.fileBytes && limits.directoryBytes<=256*1024*1024)
        precondition((1...32).contains(limits.files))
        self.directory=directory;self.origin=origin;self.duration=duration;self.limits=limits;self.clock=clock;hooks=ioHooks;self.lifecycle=lifecycle
        // One reusable timer, independent of potentially stalled file IO. Its
        // handler checks the current session under lock, so a cancelled old
        // deadline cannot finish a later rearmed session.
        timer=DispatchSource.makeTimerSource(queue:DispatchQueue.global(qos:.utility))
        timer.setEventHandler { [weak self] in self?.deadlineReached() }
        timer.schedule(deadline:.distantFuture);timer.resume()
    }
    deinit {timer.cancel()}
    var status:String {lock.lock();defer{lock.unlock()};return message}
    var active:Bool {lock.lock();defer{lock.unlock()};return session?.terminal==nil && session != nil}
    var recording:Bool {lock.lock();defer{lock.unlock()};return session?.startedAt != nil && session?.terminal==nil}
    var awaitingGameplay:Bool {lock.lock();defer{lock.unlock()};return session != nil && session?.startedAt==nil && session?.terminal==nil}
    var canArm:Bool {lock.lock();defer{lock.unlock()};return session==nil}
    var lastSavedURL:URL? {lock.lock();defer{lock.unlock()};return savedURL}

    func arm(identity:KleptonPewTrace.Identity)throws {
        guard identity.valid else{throw CaptureError.invalidIdentity}
        let now=clock();guard now.isFinite else{throw CaptureError.invalidIdentity}
        lock.lock();defer{lock.unlock()}
        guard session==nil else{throw CaptureError.busy}
        let next=Session(identity:identity,armedAt:now,capacity:limits.pendingOperations)
        next.deadline = .now()+300;session=next
        timer.schedule(deadline:next.deadline)
        message="Waiting for active weapon controls to record shooting. Expires in five minutes."
        savedURL=nil
    }

    private func lifecycleLocked(_ kind:LifecycleEvent.Kind,_ s:Session,reason:FinishReason?=nil,
                                 finalization:Finalization?=nil)->LifecycleEvent {
        // Exhaustion affects companion admission only, never recorder data or
        // gameplay. A receiver must permanently retire this recorder lifetime.
        let exhausted=lifecycleRevision==UInt64.max
        if !exhausted {lifecycleRevision+=1}
        return .init(kind:kind,session:.init(recorderLifetime:recorderLifetime,sessionID:s.id,owner:s.owner,
            identity:s.header?.identity ?? s.identity,origin:origin),revision:lifecycleRevision,revisionExhausted:exhausted,
            started:s.startedAt != nil,lastSequence:s.lastSequence,lastAcceptedSequence:s.lastAcceptedSequence,
            reason:reason,incomplete:s.incomplete || (finalization.map{!$0.complete} ?? false),finalization:finalization)
    }
    private func notify(_ events:[LifecycleEvent]) {
        guard let lifecycle else{return}
        for event in events {lifecycle(event)}
    }
    #if KL_PEW_LIFECYCLE_TESTING
    func testSeedLifecycleRevision(_ value:UInt64) {lock.lock();lifecycleRevision=value;lock.unlock()}
    #endif

    // Call before the first consumed update/reset, with both recognizers' exact
    // before-states. A later readiness loss does not silently discard records;
    // the caller explicitly finishes on immersive/background exit. The immutable
    // producer identifies one controller/model lifetime, not a hand or room.
    // Claim ownership before readiness so that owner's immersive exit can
    // cancel its waiting arm, without an old renderer cancelling a new arm.
    @discardableResult func beginIfReady(owner:UUID,initialStates:[KleptonPewPew.TraceState],gameReady:Bool,
                                        identity:KleptonPewTrace.Identity?=nil)->Bool {
        var events=[LifecycleEvent]()
        lock.lock();defer{lock.unlock();notify(events)}
        guard let s=session,s.terminal==nil else{return false}
        if let current=s.owner,current != owner {rejectProducerLocked(s,events:&events);return false}
        s.owner=owner
        if s.startedAt != nil {return true}
        let now=clock()
        guard now.isFinite,now>=s.armedAt else{cancelArmedLocked(s,reason:.captureClock,events:&events);return false}
        guard now-s.armedAt<=300 else{cancelArmedLocked(s,reason:.armedExpired,events:&events);return false}
        guard gameReady else{return false}
        let effectiveIdentity=identity ?? s.identity
        guard effectiveIdentity.valid,effectiveIdentity.sourceSHA256==s.identity.sourceSHA256,
              initialStates.count==2,initialStates.allSatisfy(Self.boundedState) else {
            cancelArmedLocked(s,reason:.invalidRecord,events:&events);return false
        }
        s.startedAt=now;s.lastClock=now;s.header = .init(identity:effectiveIdentity,initialStates:initialStates,origin:origin)
        s.deadline = .now()+duration;timer.schedule(deadline:s.deadline)
        message="Recording shooting locally for up to 30 seconds."
        events.append(lifecycleLocked(.acceptedRecordingStarted,s))
        scheduleLocked(s);return true
    }

    // No encoder, hash, filesystem call or IO queue wait occurs on this path.
    // A small memory-only lock orders invocations with UI stop requests; the IO
    // worker never holds it while opening, encoding, writing or syncing files.
    @discardableResult func recordUpdate(owner:UUID,hand:Int,sample:KleptonHandSample,side:Int,scale:Float,observedAt:Double,now:Double,context:UInt64,
                      output:KleptonPewPew.Output,after:KleptonPewPew.TraceState,
                      jointRotations:KleptonPewTrace.JointRotations?=nil)->AcceptedOperation? {
        enqueue(owner:owner,shape:(0...1).contains(hand) && sample.fingers.count<=4 && Self.boundedState(after)
                && (jointRotations.map{$0.matches(sample)} ?? true)) {sequence in
            .update(sequence:sequence,hand:hand,sample:sample,side:side,scale:scale,observedAt:observedAt,now:now,context:context,output:output,after:after,jointRotations:jointRotations)
        }
    }
    @discardableResult func recordReset(owner:UUID,hand:Int,time:Double,reason:String,after:KleptonPewPew.TraceState)->AcceptedOperation? {
        enqueue(owner:owner,shape:(0...1).contains(hand) && !reason.isEmpty && reason.utf8.prefix(65).count<=64 && Self.boundedState(after)) {sequence in
            .reset(sequence:sequence,hand:hand,time:time,reason:reason,after:after)
        }
    }
    private static func boundedState(_ s:KleptonPewPew.TraceState)->Bool {
        s.version==KleptonPewPew.traceStateVersion && s.output.reason.utf8.prefix(65).count<=64 && (try? s.output.value()) != nil
    }
    private func enqueue(owner:UUID,shape:Bool,make:(UInt64)->KleptonPewTrace.Operation)->AcceptedOperation? {
        var events=[LifecycleEvent]()
        lock.lock();defer{lock.unlock();notify(events)}
        guard let s=session,s.terminal==nil else{return nil}
        guard s.owner==owner else{rejectProducerLocked(s,events:&events);return nil}
        guard let start=s.startedAt,let identity=s.header?.identity else{return nil}
        let captureTime=clock()
        guard captureTime.isFinite,captureTime >= (s.lastClock ?? start) else {
            s.lastSequence+=1;stopLocked(s,reason:.captureClock,incomplete:true,events:&events);return nil
        }
        s.lastClock=captureTime
        if captureTime-start>=duration {stopLocked(s,reason:.durationComplete,incomplete:false,events:&events);return nil}
        s.lastSequence+=1
        guard shape else{stopLocked(s,reason:.invalidRecord,incomplete:true,events:&events);return nil}
        guard s.lastSequence<=UInt64(limits.operations) else{stopLocked(s,reason:.operationLimit,incomplete:true,events:&events);return nil}
        guard s.pending<s.ring.count else{stopLocked(s,reason:.backpressure,incomplete:true,events:&events);return nil}
        let operation=make(s.lastSequence)
        guard operation.hasBoundedCaptureShape,
              operation.update.map({$0.sample.inputSchema==s.header?.inputSchema}) ?? true else{stopLocked(s,reason:.invalidRecord,incomplete:true,events:&events);return nil}
        s.ring[s.tail]=operation;s.tail=(s.tail+1)%s.ring.count;s.pending+=1
        s.lastAcceptedSequence=operation.sequence
        scheduleLocked(s)
        return AcceptedOperation(sessionID:s.id,owner:owner,sequence:operation.sequence,
                                 hand:operation.hand,kind:operation.kind,identity:identity)
    }
    private func rejectProducerLocked(_ s:Session,events:inout [LifecycleEvent]) {
        if s.startedAt==nil {cancelArmedLocked(s,reason:.producerChanged,events:&events);return}
        // Reserve one missing sequence slot for this producer discontinuity.
        // It is an explicit gap, never a fabricated update/reset or foreign
        // initial state. The accepted prefix remains FIFO and cannot be called
        // a complete recording even if the replacement never sends an update.
        s.lastSequence+=1
        stopLocked(s,reason:.producerChanged,incomplete:true,events:&events)
    }
    private func stopLocked(_ s:Session,reason:FinishReason,incomplete:Bool,events:inout [LifecycleEvent]) {
        let changed=s.terminal==nil || (!s.incomplete && incomplete)
        if s.terminal==nil {s.terminal=reason}
        s.incomplete = s.incomplete || incomplete
        if changed {events.append(lifecycleLocked(.acceptanceStopped,s,reason:reason))}
        timer.schedule(deadline:.distantFuture)
        message=s.incomplete ? "Finishing an incomplete local shooting trace.":"Finishing the local shooting recording."
        scheduleLocked(s)
    }
    private func cancelArmedLocked(_ s:Session,reason:FinishReason,events:inout [LifecycleEvent]) {
        guard session===s else{return}
        session=nil;s.terminal=reason;s.finished.leave()
        events.append(lifecycleLocked(.acceptanceStopped,s,reason:reason))
        events.append(lifecycleLocked(.finalized,s,reason:reason,finalization:.init(writtenOperations:0,droppedOperations:0,complete:false,savedURL:nil)))
        timer.schedule(deadline:.distantFuture)
        message=reason == .armedExpired ? "Shooting recording expired before gameplay.":"Shooting recording cancelled."
    }
    private func deadlineReached() {
        var events=[LifecycleEvent]()
        lock.lock();defer{lock.unlock();notify(events)}
        guard let s=session,s.terminal==nil else{return}
        let now=clock()
        guard now.isFinite,now >= (s.lastClock ?? s.armedAt) else {
            if s.startedAt==nil {cancelArmedLocked(s,reason:.captureClock,events:&events)}
            else {stopLocked(s,reason:.captureClock,incomplete:true,events:&events)}
            return
        }
        // Dispatch's deadline also bounds a capture whose supplied monotonic
        // clock unexpectedly stops advancing. A late event from an older
        // schedule only reschedules the current session's own deadline.
        if DispatchTime.now().uptimeNanoseconds<s.deadline.uptimeNanoseconds {
            timer.schedule(deadline:s.deadline);return
        }
        if s.startedAt==nil {cancelArmedLocked(s,reason:.armedExpired,events:&events)}
        else {stopLocked(s,reason:.durationComplete,incomplete:false,events:&events)}
    }
    private func scheduleLocked(_ s:Session) {
        guard !s.drainScheduled else{return};s.drainScheduled=true
        io.async { [self] in drain(s) }
    }
    private func next(_ s:Session)->Work? {
        lock.lock();defer{lock.unlock()}
        guard session===s else{return nil}
        if !s.headerTaken,let header=s.header {s.headerTaken=true;return .header(header)}
        if s.pending>0 {
            let operation=s.ring[s.head]!;s.ring[s.head]=nil;s.head=(s.head+1)%s.ring.count;s.pending-=1
            return .operation(operation)
        }
        if s.terminal != nil {return .finish}
        s.drainScheduled=false;return nil
    }

    private func encoded(_ record:KleptonPewTrace.Record)throws->Data {
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
        var data=try encoder.encode(record);data.append(10)
        guard data.count<=Self.maximumLineBytes else{throw CaptureError.invalidInitialState}
        return data
    }
    private func write(_ data:Data,to s:Session)throws {
        guard let file=s.file else{throw CocoaError(.fileWriteUnknown)}
        if let write=hooks.write {try write(file,data)} else {try file.write(contentsOf:data)}
        s.bytes+=data.count
    }
    private func synchronize(_ file:FileHandle)throws {
        if let sync=hooks.synchronize {try sync(file)} else {try file.synchronize()}
    }
    private func prepare(_ s:Session,_ header:KleptonPewTrace.Header)throws {
        hooks.beforeOpen?()
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let keys:Set<URLResourceKey>=[.isRegularFileKey,.isDirectoryKey,.fileSizeKey]
        guard let entries=FileManager.default.enumerator(at:directory,includingPropertiesForKeys:Array(keys),options:[.skipsSubdirectoryDescendants]) else {
            throw CocoaError(.fileReadUnknown)
        }
        var bytes=0,count=0,visited=0
        while let url=entries.nextObject() as? URL {
            visited+=1
            guard visited<=64 else{throw FinishReason.storageLimit}
            let values=try url.resourceValues(forKeys:keys)
            if values.isRegularFile==true {
                count+=1;let size=values.fileSize ?? limits.directoryBytes
                guard size>=0,size<=limits.directoryBytes-bytes else{throw FinishReason.storageLimit}
                bytes+=size
            }
        }
        guard count<limits.files,bytes<=limits.directoryBytes-limits.fileBytes else{throw FinishReason.storageLimit}
        let data=try encoded(.header(header))
        guard data.count<=limits.fileBytes-Self.footerReserve else{throw FinishReason.fileLimit}
        let url=directory.appendingPathComponent(s.id+".pew.partial")
        // UUID plus exclusive creation avoids replacing any previous capture.
        let descriptor=open(url.path,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC,S_IRUSR|S_IWUSR)
        guard descriptor>=0 else{throw CocoaError(.fileWriteUnknown)}
        s.partialURL=url;s.file=FileHandle(fileDescriptor:descriptor,closeOnDealloc:true)
        try write(data,to:s)
    }
    private func fail(_ s:Session,reason:FinishReason) {
        var events=[LifecycleEvent]()
        lock.lock();defer{lock.unlock();notify(events)}
        guard session===s else{return}
        let changed = !s.incomplete || s.terminal != reason
        s.incomplete=true;s.terminal=reason;s.ioFailed = reason == .writeFailure
        if changed {events.append(lifecycleLocked(.acceptanceStopped,s,reason:reason))}
        // All lost operations form one explicit suffix gap. No queued session
        // or silent resume can reorder an accepted operation around it.
        for i in s.ring.indices {s.ring[i]=nil};s.pending=0;s.head=s.tail
        message="Finishing an incomplete local shooting trace."
    }
    private func drain(_ s:Session) {
        while let work=next(s) {
            switch work {
            case .header(let header):
                do {try prepare(s,header)}
                catch let reason as FinishReason {fail(s,reason:reason)}
                catch {fail(s,reason:.writeFailure)}
            case .operation(let operation):
                do {
                    let data=try encoded(.operation(operation))
                    guard s.bytes+data.count<=limits.fileBytes-Self.footerReserve else{throw FinishReason.fileLimit}
                    try write(data,to:s);s.written+=1
                } catch let reason as FinishReason {fail(s,reason:reason)}
                catch {fail(s,reason:.writeFailure)}
            case .finish:close(s);return
            }
        }
    }
    private func close(_ s:Session) {
        lock.lock()
        let last=s.lastSequence,reason=s.terminal ?? .userStopped,incomplete=s.incomplete
        lock.unlock()
        let dropped=last-s.written
        var complete = !incomplete && !s.ioFailed && dropped==0 && s.written>0
        var finalReason=s.written==0 && !incomplete ? FinishReason.noOperations:reason
        var finalURL=s.partialURL
        if let file=s.file {
            var footerOffset:UInt64?
            do {
                // Flush the valid prefix before claiming a complete footer.
                try synchronize(file)
                if dropped>0 {
                    let gap=KleptonPewTrace.Gap(firstSequence:s.written+1,lastSequence:last,reason:reason.rawValue)
                    try write(try encoded(.gap(gap)),to:s)
                }
                footerOffset=try file.offset()
                let footer=KleptonPewTrace.Footer(lastSequence:last,operationCount:s.written,droppedOperations:dropped,complete:complete,reason:finalReason.rawValue)
                try write(try encoded(.footer(footer)),to:s)
                guard s.bytes<=limits.fileBytes else{throw FinishReason.fileLimit}
                try synchronize(file);try file.close();s.file=nil
                if !s.ioFailed,let partial=s.partialURL {
                    let destination=directory.appendingPathComponent(s.id+(complete ? ".pew.jsonl":".pew.incomplete.jsonl"))
                    try FileManager.default.moveItem(at:partial,to:destination);finalURL=destination
                }
            } catch {
                complete=false;finalReason = .writeFailure;s.ioFailed=true
                // If final sync failed after a true footer, remove that claim.
                // A failed rewrite remains .partial and is never advertised as
                // complete, even if the OS had already accepted some bytes.
                if let footerOffset {
                    try? file.truncate(atOffset:footerOffset);try? file.seek(toOffset:footerOffset)
                    let footer=KleptonPewTrace.Footer(lastSequence:last,operationCount:s.written,droppedOperations:dropped,complete:false,reason:finalReason.rawValue)
                    if let data=try? encoded(.footer(footer)) {try? file.write(contentsOf:data)}
                }
                try? file.close();s.file=nil
            }
        } else {complete=false}
        if let url=finalURL,!FileManager.default.fileExists(atPath:url.path) {finalURL=nil;complete=false}
        lock.lock()
        if session===s {
            session=nil;savedURL=finalURL
            timer.schedule(deadline:.distantFuture)
            if complete {message="Shooting trace saved on this headset."}
            else if finalReason == .storageLimit {message="Local shooting-recording storage is full. Review saved traces before recording again."}
            else {message=finalURL==nil ? "Shooting recording could not be saved.":"Recording stopped early; an incomplete local trace was saved."}
        }
        let finalized=lifecycleLocked(.finalized,s,reason:finalReason,finalization:.init(
            writtenOperations:s.written,droppedOperations:dropped,complete:complete,savedURL:finalURL))
        s.finished.leave();lock.unlock();notify([finalized])
    }

    // Optional process-exit drain is bounded. A timeout leaves the file partial
    // without a successful completion claim; never use an unbounded queue.sync.
    // The return value reports drainage, not trace completeness or replay parity.
    @discardableResult func finish(reason:FinishReason = .userStopped,waitTimeout:TimeInterval=0)->Bool {
        finish(matchingOwner:nil,reason:reason,waitTimeout:waitTimeout)
    }
    // Renderer teardown is scoped to its own model lifetime. An unclaimed or
    // foreign arm belongs to no work this renderer may stop or wait for. A true
    // return in that case means no matching session remains, not global drain.
    @discardableResult func finish(owner:UUID,reason:FinishReason = .immersiveExit,waitTimeout:TimeInterval=0)->Bool {
        finish(matchingOwner:owner,reason:reason,waitTimeout:waitTimeout)
    }
    private func finish(matchingOwner owner:UUID?,reason:FinishReason,waitTimeout:TimeInterval)->Bool {
        var events=[LifecycleEvent]()
        lock.lock()
        guard let s=session else{lock.unlock();return true}
        if let owner,s.owner != owner {lock.unlock();return true}
        if s.startedAt==nil {cancelArmedLocked(s,reason:reason,events:&events);lock.unlock();notify(events);return true}
        let ordinaryStop=reason == .userStopped || reason == .immersiveExit || reason == .durationComplete
        stopLocked(s,reason:reason,incomplete:!ordinaryStop,events:&events);lock.unlock();notify(events)
        guard waitTimeout.isFinite,waitTimeout>0 else{return s.finished.wait(timeout:.now()) == .success}
        return s.finished.wait(timeout:.now()+min(waitTimeout,2)) == .success
    }
}

extension KleptonPewTraceCapture.FinishReason:Error {}
