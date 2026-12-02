import Foundation

@main enum PewAcceptedOperationTests {
    typealias Capture=KleptonPewTraceCapture
    typealias Tag=Capture.AcceptedOperation
    static var checks=0
    static func check(_ ok:Bool,_ why:String) {checks+=1;if !ok {fatalError(why)}}
    final class Clock:@unchecked Sendable {
        let lock=NSLock();var value=1000.0
        func now()->Double {lock.lock();defer{lock.unlock()};return value}
        func set(_ v:Double) {lock.lock();value=v;lock.unlock()}
    }
    final class Gate:@unchecked Sendable {
        let entered=DispatchSemaphore(value:0),release=DispatchSemaphore(value:0)
        func pause() {entered.signal();release.wait()}
        func wait() {precondition(entered.wait(timeout:.now()+2) == .success)}
    }
    final class Tags:@unchecked Sendable {
        private let lock=NSLock();private var values=[Tag]()
        func append(_ tag:Tag) {lock.lock();values.append(tag);lock.unlock()}
        func sorted()->[Tag] {lock.lock();defer{lock.unlock()};return values.sorted{$0.sequence<$1.sequence}}
    }
    static let armed=KleptonPewTrace.Identity(sourceSHA256:String(repeating:"a",count:64),
        settingsSHA256:String(repeating:"b",count:64),build:"synthetic-accepted-token")
    static let effective=KleptonPewTrace.Identity(sourceSHA256:armed.sourceSHA256,
        settingsSHA256:String(repeating:"c",count:64),build:armed.build,platform:"host fixture",compiler:"Swift fixture")
    static let initial=[KleptonPewPew().traceState(),KleptonPewPew().traceState()]
    @discardableResult static func update(_ capture:Capture,_ owner:UUID,_ hand:Int,
                                          _ time:Double,_ model:inout KleptonPewPew)->Tag? {
        let sample=KleptonHandSample()
        let result=model.update(sample,side:hand,scale:1,observedAt:time,now:time,context:3)
        return capture.recordUpdate(owner:owner,hand:hand,sample:sample,side:hand,scale:1,
            observedAt:time,now:time,context:3,output:result,after:model.traceState())
    }
    @discardableResult static func reset(_ capture:Capture,_ owner:UUID,_ hand:Int,
                                         _ time:Double,_ model:inout KleptonPewPew)->Tag? {
        model.reset(at:time)
        return capture.recordReset(owner:owner,hand:hand,time:time,reason:"fixture_reset",after:model.traceState())
    }
    static func records(_ capture:Capture)throws->[KleptonPewTrace.Record] {
        try KleptonPewTrace.decodeJSONLines(Data(contentsOf:capture.lastSavedURL!))
    }
    static func operations(_ rows:[KleptonPewTrace.Record])->[KleptonPewTrace.Operation] {
        rows.compactMap {if case .operation(let o)=$0 {return o};return nil}
    }
    static func footer(_ rows:[KleptonPewTrace.Record])->KleptonPewTrace.Footer {
        guard case .footer(let end)=rows.last! else{fatalError("missing footer")};return end
    }
    static func main()throws {
        let root=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let owner=UUID(),otherOwner=UUID()
        func fresh(_ name:String,_ clock:Clock,_ limits:Capture.Limits = .init(),hooks:Capture.IOHooks = .init())->Capture {
            Capture(directory:root.appendingPathComponent(name,isDirectory:true),limits:limits,clock:clock.now,ioHooks:hooks)
        }
        func start(_ capture:Capture,_ producer:UUID?=nil)throws {
            try capture.arm(identity:armed)
            check(capture.beginIfReady(owner:producer ?? owner,initialStates:initial,gameReady:true,identity:effective),"fixture begins with exact effective identity")
        }

        let idleClock=Clock(),idle=fresh("idle",idleClock);var model=KleptonPewPew()
        check(update(idle,owner,0,1,&model)==nil,"disabled update has no accepted tag")
        check(reset(idle,owner,0,2,&model)==nil,"disabled reset has no accepted tag")
        try idle.arm(identity:armed)
        _=idle.beginIfReady(owner:owner,initialStates:initial,gameReady:false)
        check(update(idle,owner,0,3,&model)==nil && reset(idle,owner,0,4,&model)==nil,
              "claimed but unstarted session cannot return tags")
        check(idle.awaitingGameplay,"unstarted refusal does not start capture")
        check(!FileManager.default.fileExists(atPath:root.appendingPathComponent("idle").path),"nil tags never start IO")
        idleClock.set(1301)
        check(!idle.beginIfReady(owner:owner,initialStates:initial,gameReady:true),"expired arm refused")
        check(update(idle,owner,0,5,&model)==nil && reset(idle,owner,0,6,&model)==nil,"expired session has no accepted tags")

        // Block the IO worker so returned tags demonstrably precede any file.
        let queueGate=Gate(),queueClock=Clock();var queueOpens=0
        let queued=fresh("queued",queueClock,hooks:.init(beforeOpen:{
            queueOpens+=1;if queueOpens==1 {queueGate.pause()}
        }))
        try start(queued);queueGate.wait();model = .init()
        let first=update(queued,owner,0,1,&model)!
        let second=reset(queued,owner,0,2,&model)!
        var otherModel=KleptonPewPew()
        let third=update(queued,owner,1,3,&otherModel)!
        check(UUID(uuidString:first.sessionID) != nil,"accepted tag exposes the actual session UUID without reading a filename")
        check(first.owner==owner && first.identity==effective && first.identity != armed,
              "tag copies actual owner and effective header identity, not armed UI metadata")
        check(first.sequence==1 && first.hand==0 && first.kind == .update,"update tag identifies the inserted record")
        check(second.sessionID==first.sessionID && second.owner==owner && second.sequence==2 && second.kind == .reset,
              "reset tag shares the same locked invocation ordering")
        check(third.sessionID==first.sessionID && third.sequence==3 && third.hand==1,"both hands share session sequence")
        check(queued.lastSavedURL==nil && !FileManager.default.fileExists(atPath:root.appendingPathComponent("queued").path),
              "accepted tags mean queued, not persisted; producer did not wait for file open")
        _=queued.finish(owner:owner)
        check(update(queued,owner,0,4,&model)==nil && reset(queued,owner,0,5,&model)==nil,"stopped session does not accept tags while draining")
        queueGate.release.signal();check(queued.finish(waitTimeout:2),"accepted operations drain")
        let queuedRows=try records(queued),queuedOps=operations(queuedRows)
        for (tag,operation) in zip([first,second,third],queuedOps) {
            check(tag.sequence==operation.sequence && tag.hand==operation.hand && tag.kind==operation.kind,
                  "returned tag is exactly the decoded accepted operation")
        }
        check(queuedOps.count==3 && footer(queuedRows).complete,"all three accepted records persisted in this successful fixture")
        if case .header(let header)=queuedRows[0] {check(first.identity==header.identity,"token identity is the persisted effective identity")}
        else {fatalError("missing header")}
        check(queued.lastSavedURL!.lastPathComponent==first.sessionID+".pew.jsonl","session ID was returned before and independently of its eventual file")
        check(KleptonPewTrace.replayFile(queued.lastSavedURL!,expectedIdentity:effective).parity,"accepted operation prefix keeps strict v2 replay behavior")

        // Rearm creates a new immutable session even for the same controller.
        try start(queued);model = .init()
        let later=update(queued,owner,0,10,&model)!
        check(later.sessionID != first.sessionID && later.sequence==1 && later.owner==first.owner,
              "same owner's later session has a distinct tag namespace")
        check(first.sequence==1 && first.identity==effective && second.sessionID==first.sessionID,
              "old returned values do not become aliases for the later session")
        _=queued.finish(waitTimeout:2)
        try start(queued,otherOwner);model = .init()
        let replacement=update(queued,otherOwner,1,20,&model)!
        check(replacement.owner==otherOwner && replacement.sessionID != later.sessionID,"replacement owner gets only its new session ID")
        check(update(queued,owner,0,21,&model)==nil,"old owner cannot obtain a tag in the replacement session")
        check(reset(queued,owner,0,22,&model)==nil,"old reset cannot tag the stopped replacement session")
        _=queued.finish(waitTimeout:2)
        let replacementRows=try records(queued)
        check(operations(replacementRows).count==1 && !footer(replacementRows).complete,
              "foreign owner preserves accepted prefix and existing discontinuity behavior")
        let wrongResetClock=Clock(),wrongReset=fresh("foreign-reset",wrongResetClock)
        try start(wrongReset,otherOwner)
        check(reset(wrongReset,owner,0,23,&model)==nil,"foreign reset is refused even before any update")
        _=wrongReset.finish(waitTimeout:2)

        let boundedClock=Clock(),boundedGate=Gate()
        var limits=Capture.Limits();limits.pendingOperations=2
        let bounded=fresh("backpressure",boundedClock,limits,hooks:.init(beforeOpen:boundedGate.pause))
        try start(bounded);boundedGate.wait();model = .init()
        let prefix=[update(bounded,owner,0,1,&model)!,reset(bounded,owner,0,2,&model)!]
        check(update(bounded,owner,0,3,&model)==nil,"backpressure attempt has no acceptance token")
        check(reset(bounded,owner,0,4,&model)==nil,"backpressure stops all later acceptance")
        boundedGate.release.signal();_=bounded.finish(waitTimeout:2)
        let boundedRows=try records(bounded),boundedEnd=footer(boundedRows)
        check(prefix.map{$0.sequence}==operations(boundedRows).map{$0.sequence},"only tokens for the accepted prefix correspond to operation rows")
        check(boundedEnd.lastSequence==3 && boundedEnd.droppedOperations==1 && !boundedEnd.complete,
              "nil rejected tag still preserves the explicit missing sequence slot")

        var operationLimits=Capture.Limits();operationLimits.operations=1
        let limitClock=Clock(),limited=fresh("operation-limit",limitClock,operationLimits)
        try start(limited);model = .init()
        check(update(limited,owner,0,1,&model) != nil && reset(limited,owner,0,2,&model)==nil,
              "operation limit returns a tag only inside the bound")
        _=limited.finish(waitTimeout:2)
        let expiryClock=Clock(),expired=fresh("expired-recording",expiryClock)
        try start(expired);expiryClock.set(1031)
        check(update(expired,owner,0,1,&model)==nil && reset(expired,owner,0,2,&model)==nil,
              "expired recording returns no tags")
        _=expired.finish(waitTimeout:2)
        for badReset in [false,true] {
            let malformedClock=Clock(),malformed=fresh(badReset ? "bad-reset":"bad-update",malformedClock)
            try start(malformed)
            if badReset {
                check(malformed.recordReset(owner:owner,hand:0,time:1,reason:"",after:initial[0])==nil,
                      "invalid reset shape has no tag")
            } else {
                var sample=KleptonHandSample();sample.fingers.append(.init())
                check(malformed.recordUpdate(owner:owner,hand:0,sample:sample,side:0,scale:1,observedAt:1,now:1,
                    context:1,output:.init(),after:initial[0])==nil,"invalid update shape has no tag")
            }
            _=malformed.finish(waitTimeout:2)
        }
        for value in [999.0,Double.nan] {
            let badClock=Clock(),badTime=fresh(value.isNaN ? "clock-nan":"clock-rollback",badClock)
            try start(badTime);badClock.set(value)
            check(reset(badTime,owner,0,1,&model)==nil,"invalid recording clock cannot issue a tag")
            _=badTime.finish(waitTimeout:2)
        }

        // Both producer calls linearize under the recorder's existing lock;
        // token collection order is intentionally not assumed to be FIFO.
        let concurrentClock=Clock(),concurrentGate=Gate(),tags=Tags()
        let concurrent=fresh("concurrent",concurrentClock,hooks:.init(beforeOpen:concurrentGate.pause))
        try start(concurrent);concurrentGate.wait()
        DispatchQueue.concurrentPerform(iterations:2) {hand in
            var local=KleptonPewPew()
            for i in 1...8 {if let tag=update(concurrent,owner,hand,Double(i),&local) {tags.append(tag)}}
            if let tag=reset(concurrent,owner,hand,9,&local) {tags.append(tag)}
        }
        let accepted=tags.sorted()
        check(accepted.count==18 && accepted.map{$0.sequence}==Array(1...18).map(UInt64.init),
              "concurrent acceptance issues unique contiguous operation sequences")
        concurrentGate.release.signal();_=concurrent.finish(waitTimeout:2)
        let concurrentOps=operations(try records(concurrent))
        check(concurrentOps.count==accepted.count,"all concurrent accepted tags have a persisted record in the clean fixture")
        for (tag,operation) in zip(accepted,concurrentOps) {
            check(tag.sequence==operation.sequence && tag.hand==operation.hand && tag.kind==operation.kind,
                  "concurrent token values match the actual lock-ordered record")
        }
        check(KleptonPewTrace.replayFile(concurrent.lastSavedURL!,expectedIdentity:effective).parity,
              "concurrent per-hand operations retain exact replay ordering")

        // Accept three operations while IO is blocked, then persist only the
        // first. Returned tags remain honest acceptance receipts, never proof
        // of persistence or completion after the writer loses the suffix.
        let failureGate=Gate(),failureClock=Clock();var writes=0
        let failure=fresh("write-failure",failureClock,hooks:.init(beforeOpen:failureGate.pause,write:{file,data in
            writes+=1
            if writes==3 {throw CocoaError(.fileWriteOutOfSpace)}
            try file.write(contentsOf:data)
        }))
        try start(failure);failureGate.wait();model = .init()
        let queuedBeforeFailure=[update(failure,owner,0,1,&model)!,reset(failure,owner,0,2,&model)!,update(failure,owner,0,3,&model)!]
        check(queuedBeforeFailure.map{$0.sequence}==[1,2,3],"writer failure cannot be anticipated as persistence at acceptance")
        failureGate.release.signal();_=failure.finish(waitTimeout:2)
        let failureRows=try records(failure),failureEnd=footer(failureRows)
        check(operations(failureRows).map{$0.sequence}==[1] && failureEnd.droppedOperations==2 && !failureEnd.complete,
              "accepted tags2/3 can be absent after an IO failure; footer reports that missing suffix")
        check(failure.lastSavedURL?.pathExtension=="partial" && !KleptonPewTrace.replayFile(failure.lastSavedURL!,expectedIdentity:effective).complete,
              "accepted token is not a persisted or complete capture certificate")
        check(queuedBeforeFailure[1].sequence==2 && queuedBeforeFailure[1].sessionID==queuedBeforeFailure[0].sessionID,
              "failure does not mutate previously returned receipt values")
        check(reset(failure,owner,0,4,&model)==nil,"finished failed session cannot issue a new token")
        print("\(checks) accepted-operation token checks passed. Tokens prove queued operations only; synthetic traces, no native companion capture.")
        print("Evidence directory: \(root.path)")
    }
}
