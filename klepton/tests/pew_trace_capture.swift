import Foundation

@main enum PewTraceCaptureTests {
    static var checks=0
    static func check(_ ok:Bool,_ why:String) {checks+=1;if !ok {fatalError(why)}}
    final class Clock:@unchecked Sendable {
        let lock=NSLock();var value:Double
        init(_ value:Double=1000){self.value=value}
        func now()->Double {lock.lock();defer{lock.unlock()};return value}
        func set(_ value:Double){lock.lock();self.value=value;lock.unlock()}
    }
    final class Gate:@unchecked Sendable {
        let entered=DispatchSemaphore(value:0),release=DispatchSemaphore(value:0)
        func pause(){entered.signal();release.wait()}
        func wait(){precondition(entered.wait(timeout:.now()+2) == .success)}
    }
    static func records(_ url:URL)throws->[KleptonPewTrace.Record] {try KleptonPewTrace.decodeJSONLines(Data(contentsOf:url))}
    static func footer(_ rows:[KleptonPewTrace.Record])->KleptonPewTrace.Footer {
        guard case .footer(let value)=rows.last! else{fatalError("missing footer")};return value
    }
    static func main()throws {
        let root=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let identity=KleptonPewTrace.Identity(sourceSHA256:String(repeating:"a",count:64),settingsSHA256:String(repeating:"b",count:64),build:"synthetic-writer-test")
        let effective=KleptonPewTrace.Identity(sourceSHA256:identity.sourceSHA256,settingsSHA256:String(repeating:"c",count:64),build:identity.build,platform:"macOS-test",compiler:"Swift-test")
        var sample=KleptonHandSample()
        sample.wrist=SIMD3(Float(bitPattern:0x80000000),3.25,-4.5)
        sample.thumb=SIMD3(Float(bitPattern:0x7fc12345),0,1)
        let scale=Float(bitPattern:0x3f800001),primaryOwner=UUID()
        func update(_ capture:KleptonPewTraceCapture,_ models:inout [KleptonPewPew],_ hand:Int,_ time:Double,_ observation:Double?=nil,owner:UUID?=nil) {
            let observed=observation ?? time-0.041
            let output=models[hand].update(sample,side:hand,scale:scale,observedAt:observed,now:time,context:0x123456789abcdef0)
            capture.recordUpdate(owner:owner ?? primaryOwner,hand:hand,sample:sample,side:hand,scale:scale,observedAt:observed,now:time,context:0x123456789abcdef0,output:output,after:models[hand].traceState())
        }
        func fresh(_ directory:String,_ clock:Clock,_ limits:KleptonPewTraceCapture.Limits = .init(),duration:Double=30,hooks:KleptonPewTraceCapture.IOHooks = .init())->KleptonPewTraceCapture {
            .init(directory:root.appendingPathComponent(directory,isDirectory:true),duration:duration,limits:limits,clock:clock.now,ioHooks:hooks)
        }
        var models=[KleptonPewPew(),KleptonPewPew()]
        _=models[0].update(sample,side:0,scale:1,observedAt:3,now:3,context:5)
        let initial=models.map{$0.traceState()},clock=Clock(),capture=fresh("clean",clock)
        check(!capture.active && capture.canArm,"capture must default off")
        update(capture,&models,0,4)
        check(!FileManager.default.fileExists(atPath:root.appendingPathComponent("clean").path),"off recorder cannot create a directory")
        try capture.arm(identity:identity)
        check(capture.awaitingGameplay && !capture.recording,"arm is separate from actual recording")
        check(!capture.beginIfReady(owner:primaryOwner,initialStates:initial,gameReady:false),"no header or sample before gameplay readiness")
        check(!FileManager.default.fileExists(atPath:root.appendingPathComponent("clean").path),"arming alone never touches disk")
        check(capture.finish(waitTimeout:0.5) && capture.canArm,"armed cancellation requires no queued IO")
        try capture.arm(identity:identity)
        let before=models.map{$0.traceState()}
        check(capture.beginIfReady(owner:primaryOwner,initialStates:before,gameReady:true,identity:effective),"bind actual effective settings when capture begins")
        update(capture,&models,0,10)
        update(capture,&models,1,10.013,Double(bitPattern:0x7ff8123456789abc))
        models[0].reset(at:10.025)
        capture.recordReset(owner:primaryOwner,hand:0,time:10.025,reason:"synthetic_reset",after:models[0].traceState())
        check(capture.beginIfReady(owner:primaryOwner,initialStates:models.map{$0.traceState()},gameReady:false),"readiness loss after start must not discard subsequent operations")
        update(capture,&models,1,10.042)
        check(capture.finish(reason:.immersiveExit,waitTimeout:2),"bounded drain completes a small local trace")
        let clean=capture.lastSavedURL!,cleanRows=try records(clean),end=footer(cleanRows)
        check(clean.lastPathComponent.hasSuffix(".pew.jsonl") && end.complete && end.operationCount==4 && end.lastSequence==4,"completed file has exact counts and final name")
        if case .header(let header)=cleanRows[0] {
            check(header.initialStates==before && header.identity==effective,"header preserves both mid-session initial states and effective identity")
            check(header.origin == .syntheticFixture,"default/test recorders explicitly declare synthetic origin")
        } else {fatalError("header")}
        let operations=cleanRows.compactMap {row->KleptonPewTrace.Operation? in if case .operation(let o)=row{return o};return nil}
        check(operations.map{$0.sequence}==[1,2,3,4] && operations.map{$0.hand}==[0,1,0,1],"update/reset invocation order crosses hands exactly")
        check(operations[0].update!.sample.wrist!.x.bits==0x80000000 && operations[0].update!.sample.wrist!.y.floatValue==3.25,"tracking-space positions and signed zero are not normalized or rounded")
        check(operations[0].update!.sample.thumb!.x.bits==0x7fc12345 && operations[1].update!.observedAt.bits==0x7ff8123456789abc,"original nonfinite Float/Double payload bits survive")
        check(operations[0].update!.now.doubleValue==10 && operations[0].update!.observedAt.doubleValue==10-0.041,"original processing and observation clocks remain distinct")
        check(KleptonPewTrace.replayFile(clean,expectedIdentity:effective).parity,"exact stateful replay accepts the writer's complete trace")
        check(KleptonPewTrace.replayFile(clean,expectedIdentity:effective).declaredOrigin == .syntheticFixture,"writer origin survives decoding/replay without implying physical attestation")
        check(!KleptonPewTrace.replayFile(clean,expectedIdentity:identity).complete,"stale UI settings hash cannot stand in for effective captured settings")

        // Inactive weapon routing can outlast the entire recording duration.
        // Keep consuming recognizer operations normally while waiting, then
        // bind the actual current states without resetting gameplay. Once
        // started, later route loss remains data, not a pause or a new window.
        let loadingClock=Clock(),loading=fresh("loading-window",loadingClock)
        models=[.init(),.init()];try loading.arm(identity:identity)
        for i in 0..<45 {
            loadingClock.set(1000+Double(i))
            check(!loading.beginIfReady(owner:primaryOwner,initialStates:models.map{$0.traceState()},gameReady:false),"inactive weapon controls cannot spend the capture window")
            update(loading,&models,i%2,Double(i+100))
        }
        check(loading.awaitingGameplay && !loading.recording,"45 seconds of loading keeps the bounded opt-in waiting")
        check(!FileManager.default.fileExists(atPath:root.appendingPathComponent("loading-window").path),"waiting updates create no recording")
        let loadedBefore=models.map{$0.traceState()}
        loadingClock.set(1045)
        check(loading.beginIfReady(owner:primaryOwner,initialStates:loadedBefore,gameReady:true),"routing readiness starts capture even when the recognizer has no valid finger sample")
        update(loading,&models,0,200)
        loadingClock.set(1074.99)
        check(loading.beginIfReady(owner:primaryOwner,initialStates:models.map{$0.traceState()},gameReady:false),"later route loss neither pauses nor restarts recording")
        update(loading,&models,1,201)
        loadingClock.set(1075.01);update(loading,&models,0,202)
        check(loading.finish(waitTimeout:2),"loading-window capture drains")
        let loadedRows=try records(loading.lastSavedURL!),loadedEnd=footer(loadedRows)
        if case .header(let header)=loadedRows[0] {
            check(header.initialStates==loadedBefore,"capture binds states after loading, not at opt-in or by resetting controls")
        } else {fatalError("loading header")}
        check(loadedEnd.complete && loadedEnd.operationCount==2 && loadedEnd.reason=="duration_complete","the full30-second limit starts at readiness and remains continuous")
        check(KleptonPewTrace.replayFile(loading.lastSavedURL!,expectedIdentity:identity).parity,"delayed capture preserves exact mid-session replay")

        let durationClock=Clock(),duration=fresh("duration",durationClock,duration:0.2)
        models=[.init(),.init()];try duration.arm(identity:identity)
        _=duration.beginIfReady(owner:primaryOwner,initialStates:models.map{$0.traceState()},gameReady:true)
        update(duration,&models,0,2000)
        durationClock.set(1000.19);update(duration,&models,0,-2000)
        durationClock.set(1000.21);update(duration,&models,0,2001)
        _=duration.finish(waitTimeout:2)
        let durationEnd=footer(try records(duration.lastSavedURL!))
        check(durationEnd.complete && durationEnd.operationCount==2 && durationEnd.reason=="duration_complete","capture duration uses separate monotonic clock, not changing input processing time")
        check(KleptonPewTrace.replayFile(duration.lastSavedURL!,expectedIdentity:identity).parity,"a recorded processing-clock rollback remains exact replay data, not a writer clock")

        let unattended=KleptonPewTraceCapture(directory:root.appendingPathComponent("unattended",isDirectory:true),duration:0.04,clock:{1000})
        models=[.init(),.init()];try unattended.arm(identity:identity)
        _=unattended.beginIfReady(owner:primaryOwner,initialStates:models.map{$0.traceState()},gameReady:true)
        update(unattended,&models,0,1)
        Thread.sleep(forTimeInterval:0.12)
        check(!unattended.active,"one reusable timer stops capture even when no further updates arrive and its supplied clock is frozen")
        _=unattended.finish(waitTimeout:2)
        check(footer(try records(unattended.lastSavedURL!)).reason=="duration_complete","unattended deadline writes an honest terminal reason")

        let gate=Gate(),busyClock=Clock()
        var small=KleptonPewTraceCapture.Limits();small.pendingOperations=2
        let busy=fresh("backpressure",busyClock,small,hooks:.init(beforeOpen:gate.pause))
        models=[.init(),.init()];try busy.arm(identity:identity)
        _=busy.beginIfReady(owner:primaryOwner,initialStates:models.map{$0.traceState()},gameReady:true);gate.wait()
        for i in 0..<5 {update(busy,&models,i%2,Double(i+1))}
        check(!busy.recording && !busy.canArm,"backpressure stops recording rather than queuing another session")
        check(!FileManager.default.fileExists(atPath:root.appendingPathComponent("backpressure").path),"producer completes while file open is deliberately blocked")
        for _ in 0..<20 {
            do {try busy.arm(identity:identity);fatalError("unbounded rearm accepted")}
            catch KleptonPewTraceCapture.CaptureError.busy {checks+=1}
        }
        let waiting=ProcessInfo.processInfo.systemUptime
        check(!busy.finish(waitTimeout:0.02),"bounded process-exit wait reports timeout")
        check(ProcessInfo.processInfo.systemUptime-waiting<0.5,"exit wait never queue.sync blocks behind stalled IO")
        gate.release.signal();check(busy.finish(waitTimeout:2),"pending incomplete trace drains once storage resumes")
        let busyRows=try records(busy.lastSavedURL!),busyEnd=footer(busyRows)
        check(!busyEnd.complete && busyEnd.lastSequence==3 && busyEnd.operationCount==2 && busyEnd.droppedOperations==1,"overflow records one exact missing suffix and stops")
        let gaps=busyRows.compactMap {r->KleptonPewTrace.Gap? in if case .gap(let g)=r{return g};return nil}
        check(gaps.count==1 && gaps[0].firstSequence==3 && gaps[0].lastSequence==3 && gaps[0].reason=="backpressure","dropped operation is explicit")
        check(!KleptonPewTrace.replayFile(busy.lastSavedURL!,expectedIdentity:identity).complete,"an incomplete trace can never claim parity")
        check(busy.canArm,"rearm becomes available only after prior drain closes")
        try busy.arm(identity:identity);check(busy.finish(waitTimeout:0.1),"rapid rearm/stop cannot revive stale writer work")

        let limitGate=Gate(),fileClock=Clock()
        var fileLimits=KleptonPewTraceCapture.Limits();fileLimits.fileBytes=8192;fileLimits.directoryBytes=32768;fileLimits.pendingOperations=128
        let limited=fresh("file-limit",fileClock,fileLimits,hooks:.init(beforeOpen:limitGate.pause))
        models=[.init(),.init()];try limited.arm(identity:identity)
        _=limited.beginIfReady(owner:primaryOwner,initialStates:models.map{$0.traceState()},gameReady:true);limitGate.wait()
        for i in 0..<50 {update(limited,&models,i%2,Double(i+1))}
        _=limited.finish();limitGate.release.signal();check(limited.finish(waitTimeout:2),"file-size failure still closes")
        let limitedURL=limited.lastSavedURL!,limitedData=try Data(contentsOf:limitedURL),limitedRows=try records(limitedURL),limitedEnd=footer(limitedRows)
        check(limitedData.count<=8192 && !limitedEnd.complete && limitedEnd.droppedOperations>0 && limitedEnd.reason=="file_limit","reserved footer space bounds file bytes and marks truncated recording")
        check(limitedEnd.operationCount+limitedEnd.droppedOperations==limitedEnd.lastSequence,"file limit accounts for every accepted invocation")

        var operationsLimits=KleptonPewTraceCapture.Limits();operationsLimits.operations=2
        let opClock=Clock(),operationLimit=fresh("operation-limit",opClock,operationsLimits)
        models=[.init(),.init()];try operationLimit.arm(identity:identity)
        _=operationLimit.beginIfReady(owner:primaryOwner,initialStates:models.map{$0.traceState()},gameReady:true)
        for i in 0..<4 {update(operationLimit,&models,i%2,Double(i))}
        _=operationLimit.finish(waitTimeout:2)
        let opEnd=footer(try records(operationLimit.lastSavedURL!))
        check(!opEnd.complete && opEnd.reason=="operation_limit" && opEnd.lastSequence==3 && opEnd.operationCount==2,"frozen capture clock cannot create unlimited records")

        let badClock=Clock(),clockCapture=fresh("clock",badClock)
        models=[.init(),.init()];try clockCapture.arm(identity:identity)
        _=clockCapture.beginIfReady(owner:primaryOwner,initialStates:models.map{$0.traceState()},gameReady:true)
        update(clockCapture,&models,0,1);badClock.set(999);update(clockCapture,&models,1,2)
        _=clockCapture.finish(waitTimeout:2)
        let clockEnd=footer(try records(clockCapture.lastSavedURL!))
        check(!clockEnd.complete && clockEnd.reason=="capture_clock_changed" && clockEnd.droppedOperations==1,"capture-clock rollback stops with an explicit gap")
        let expireClock=Clock(),expired=fresh("expired",expireClock)
        try expired.arm(identity:identity);expireClock.set(1301)
        check(!expired.beginIfReady(owner:primaryOwner,initialStates:models.map{$0.traceState()},gameReady:true) && expired.canArm,"armed capture has finite lifetime")
        check(!FileManager.default.fileExists(atPath:root.appendingPathComponent("expired").path),"expired arm never creates a trace")

        var writes=0,wasMain=false
        let failedClock=Clock(),failure=fresh("write-failure",failedClock,hooks:.init(write:{file,data in
            writes+=1;wasMain = wasMain || Thread.isMainThread
            if writes==2 {try file.write(contentsOf:data.prefix(data.count/2));throw CocoaError(.fileWriteOutOfSpace)}
            try file.write(contentsOf:data)
        }))
        models=[.init(),.init()];try failure.arm(identity:identity)
        _=failure.beginIfReady(owner:primaryOwner,initialStates:models.map{$0.traceState()},gameReady:true)
        for i in 0..<5 {update(failure,&models,i%2,Double(i))}
        _=failure.finish(waitTimeout:2)
        check(!wasMain,"all injected file writes run off the producer/main thread")
        check(failure.lastSavedURL?.pathExtension=="partial" && !KleptonPewTrace.replayFile(failure.lastSavedURL!,expectedIdentity:identity).complete,"partial write failure cannot become a completed trace")

        var syncs=0
        let syncClock=Clock(),syncFailure=fresh("sync-failure",syncClock,hooks:.init(synchronize:{file in
            syncs+=1;if syncs==2 {throw CocoaError(.fileWriteOutOfSpace)};try file.synchronize()
        }))
        models=[.init(),.init()];try syncFailure.arm(identity:identity)
        _=syncFailure.beginIfReady(owner:primaryOwner,initialStates:models.map{$0.traceState()},gameReady:true);update(syncFailure,&models,0,1)
        _=syncFailure.finish(waitTimeout:2)
        check(syncFailure.lastSavedURL?.pathExtension=="partial","failed final sync cannot rename a trace complete")
        check(!footer(try records(syncFailure.lastSavedURL!)).complete,"failed final sync removes a true footer claim")
        check(!KleptonPewTrace.replayFile(syncFailure.lastSavedURL!,expectedIdentity:identity).parity,"partial filename remains an independent finalization guard")

        var quota=KleptonPewTraceCapture.Limits();quota.files=1
        let quotaClock=Clock(),quotaCapture=fresh("clean",quotaClock,quota)
        let savedBytes=try Data(contentsOf:clean)
        models=[.init(),.init()];try quotaCapture.arm(identity:identity)
        _=quotaCapture.beginIfReady(owner:primaryOwner,initialStates:models.map{$0.traceState()},gameReady:true);update(quotaCapture,&models,0,1)
        _=quotaCapture.finish(waitTimeout:2)
        check(quotaCapture.lastSavedURL==nil && quotaCapture.status.contains("storage is full"),"directory file quota refuses a new recording")
        check(try Data(contentsOf:clean)==savedBytes,"storage limits never delete or replace an older trace")

        let byteDirectory=root.appendingPathComponent("byte-quota",isDirectory:true)
        try FileManager.default.createDirectory(at:byteDirectory,withIntermediateDirectories:true)
        let retained=byteDirectory.appendingPathComponent("retained.bin")
        try Data(repeating:7,count:4096).write(to:retained)
        var byteLimits=KleptonPewTraceCapture.Limits();byteLimits.fileBytes=8192;byteLimits.directoryBytes=8192
        let byteClock=Clock(),byteQuota=fresh("byte-quota",byteClock,byteLimits)
        models=[.init(),.init()];try byteQuota.arm(identity:identity)
        _=byteQuota.beginIfReady(owner:primaryOwner,initialStates:models.map{$0.traceState()},gameReady:true);update(byteQuota,&models,0,1)
        _=byteQuota.finish(waitTimeout:2)
        check(byteQuota.lastSavedURL==nil && byteQuota.status.contains("storage is full"),"directory byte quota reserves the bounded maximum before opening")
        check(try Data(contentsOf:retained)==Data(repeating:7,count:4096),"byte quota never removes existing files")

        let malformedClock=Clock(),malformed=fresh("malformed",malformedClock)
        models=[.init(),.init()];try malformed.arm(identity:identity)
        _=malformed.beginIfReady(owner:primaryOwner,initialStates:models.map{$0.traceState()},gameReady:true)
        var oversized=sample;oversized.fingers.append(.init())
        malformed.recordUpdate(owner:primaryOwner,hand:0,sample:oversized,side:0,scale:1,observedAt:1,now:1,context:1,output:.init(),after:models[0].traceState())
        _=malformed.finish(waitTimeout:2)
        let malformedEnd=footer(try records(malformed.lastSavedURL!))
        check(!malformedEnd.complete && malformedEnd.reason=="invalid_record" && malformedEnd.droppedOperations==1,"producer bounds malformed input before sample boxing/encoding")

        let invalidClock=Clock(),invalidCapture=fresh("invalid-clock",invalidClock)
        models=[.init(),.init()];try invalidCapture.arm(identity:identity)
        _=invalidCapture.beginIfReady(owner:primaryOwner,initialStates:models.map{$0.traceState()},gameReady:true)
        update(invalidCapture,&models,0,1);invalidClock.set(.nan);update(invalidCapture,&models,0,2)
        _=invalidCapture.finish(waitTimeout:2)
        check(footer(try records(invalidCapture.lastSavedURL!)).reason=="capture_clock_changed","nonfinite capture clock also stops explicitly")

        // Two compositor instances own separate classifier lifetimes. A
        // global recorder must never splice the replacement's state into the
        // prior header, nor let a delayed old teardown cancel a new arm.
        let replacementOwner=UUID(),ownershipClock=Clock()
        let waitingOwner=fresh("owner-waiting",ownershipClock)
        models=[.init(),.init()];try waitingOwner.arm(identity:identity)
        check(waitingOwner.finish(owner:primaryOwner) && waitingOwner.awaitingGameplay,"owner-scoped teardown cannot cancel an unclaimed future arm")
        check(!waitingOwner.beginIfReady(owner:primaryOwner,initialStates:models.map{$0.traceState()},gameReady:false),"producer binds before gameplay readiness")
        check(waitingOwner.finish(owner:replacementOwner) && waitingOwner.awaitingGameplay,"other renderer cannot stop a claimed waiting arm")
        check(waitingOwner.finish(owner:primaryOwner) && waitingOwner.canArm,"claiming renderer exit cancels its waiting arm")
        check(!FileManager.default.fileExists(atPath:root.appendingPathComponent("owner-waiting").path),"waiting owner lifecycle never writes a header")
        try waitingOwner.arm(identity:identity)
        _=waitingOwner.beginIfReady(owner:primaryOwner,initialStates:models.map{$0.traceState()},gameReady:false)
        check(!waitingOwner.beginIfReady(owner:replacementOwner,initialStates:models.map{$0.traceState()},gameReady:true) && waitingOwner.canArm,"producer switch before readiness cancels rather than adopting foreign states")

        let switchBegin=fresh("owner-switch-begin",ownershipClock)
        var originalModels=[KleptonPewPew(),KleptonPewPew()],replacementModels=[KleptonPewPew(),KleptonPewPew()]
        _=originalModels[0].update(sample,side:0,scale:1,observedAt:1,now:1,context:9)
        try switchBegin.arm(identity:identity)
        check(switchBegin.beginIfReady(owner:primaryOwner,initialStates:originalModels.map{$0.traceState()},gameReady:true),"original mid-session states bind once")
        originalModels[0].reset(at:2)
        switchBegin.recordReset(owner:primaryOwner,hand:0,time:2,reason:"original_owner",after:originalModels[0].traceState())
        check(!switchBegin.beginIfReady(owner:replacementOwner,initialStates:replacementModels.map{$0.traceState()},gameReady:true),"replacement producer must not reuse the old trace header")
        replacementModels[0].reset(at:3)
        switchBegin.recordReset(owner:replacementOwner,hand:0,time:3,reason:"replacement_owner",after:replacementModels[0].traceState())
        check(switchBegin.finish(waitTimeout:2),"producer-switch prefix drains")
        let ownerRows=try records(switchBegin.lastSavedURL!),ownerEnd=footer(ownerRows)
        check(!ownerEnd.complete && ownerEnd.reason=="producer_changed" && ownerEnd.lastSequence==2 && ownerEnd.operationCount==1 && ownerEnd.droppedOperations==1,"producer discontinuity creates exactly one missing slot and incomplete footer")
        let ownerOps=ownerRows.compactMap {r->KleptonPewTrace.Operation? in if case .operation(let o)=r{return o};return nil}
        let ownerGaps=ownerRows.compactMap {r->KleptonPewTrace.Gap? in if case .gap(let g)=r{return g};return nil}
        check(ownerOps.count==1 && ownerOps[0].reset?.reason=="original_owner","foreign initial/reset state never enters the operation prefix")
        check(ownerGaps.count==1 && ownerGaps[0].firstSequence==2 && ownerGaps[0].lastSequence==2 && ownerGaps[0].reason=="producer_changed","begin mismatch is an explicit discontinuity even without a later operation")
        check(!KleptonPewTrace.replayFile(switchBegin.lastSavedURL!,expectedIdentity:identity).complete,"producer changes cannot produce accepted complete recordings")

        for resetInstead in [false,true] {
            let switched=fresh(resetInstead ? "owner-switch-reset":"owner-switch-update",ownershipClock)
            originalModels=[.init(),.init()];replacementModels=[.init(),.init()]
            try switched.arm(identity:identity)
            _=switched.beginIfReady(owner:primaryOwner,initialStates:originalModels.map{$0.traceState()},gameReady:true)
            update(switched,&originalModels,0,1)
            if resetInstead {
                replacementModels[0].reset(at:2)
                switched.recordReset(owner:replacementOwner,hand:0,time:2,reason:"foreign_reset",after:replacementModels[0].traceState())
            } else {update(switched,&replacementModels,0,2,owner:replacementOwner)}
            check(!switched.recording,"record calls enforce ownership even when replacement skips begin")
            _=switched.finish(waitTimeout:2)
            let end=footer(try records(switched.lastSavedURL!))
            check(!end.complete && end.reason=="producer_changed" && end.operationCount==1 && end.droppedOperations==1,"foreign update/reset stops before boxing or accepting state")
        }

        let rearmed=fresh("owner-rearm",ownershipClock)
        originalModels=[.init(),.init()];replacementModels=[.init(),.init()]
        try rearmed.arm(identity:identity)
        _=rearmed.beginIfReady(owner:primaryOwner,initialStates:originalModels.map{$0.traceState()},gameReady:true)
        update(rearmed,&originalModels,0,1)
        check(rearmed.finish(owner:primaryOwner,waitTimeout:2),"original owner drains its recording")
        try rearmed.arm(identity:identity)
        check(rearmed.finish(owner:primaryOwner) && rearmed.awaitingGameplay,"duplicate old teardown leaves a newly unclaimed arm alone")
        _=rearmed.beginIfReady(owner:replacementOwner,initialStates:replacementModels.map{$0.traceState()},gameReady:false)
        check(rearmed.finish(owner:primaryOwner) && rearmed.awaitingGameplay,"duplicate old teardown leaves replacement's waiting arm alone")
        check(rearmed.beginIfReady(owner:replacementOwner,initialStates:replacementModels.map{$0.traceState()},gameReady:true),"replacement starts from its own exact snapshots after explicit rearm")
        update(rearmed,&replacementModels,1,2,owner:replacementOwner)
        check(rearmed.finish(owner:primaryOwner) && rearmed.recording,"duplicate old teardown cannot stop replacement gameplay capture")
        check(rearmed.finish(owner:replacementOwner,waitTimeout:2),"only current renderer owner stops its capture")
        check(KleptonPewTrace.replayFile(rearmed.lastSavedURL!,expectedIdentity:identity).parity,"replacement recorder lifetime replays independently")
        try rearmed.arm(identity:identity)
        _=rearmed.beginIfReady(owner:replacementOwner,initialStates:replacementModels.map{$0.traceState()},gameReady:false)
        check(rearmed.finish(reason:.userStopped) && rearmed.canArm,"explicit global UI stop still cancels a foreign-owned waiting arm")

        let ownerGate=Gate(),blockedOwner=fresh("owner-scoped-wait",ownershipClock,hooks:.init(beforeOpen:ownerGate.pause))
        originalModels=[.init(),.init()];try blockedOwner.arm(identity:identity)
        _=blockedOwner.beginIfReady(owner:primaryOwner,initialStates:originalModels.map{$0.traceState()},gameReady:true);ownerGate.wait()
        update(blockedOwner,&originalModels,0,1)
        let foreignWaiting=ProcessInfo.processInfo.systemUptime
        check(blockedOwner.finish(owner:replacementOwner,waitTimeout:2) && blockedOwner.recording,"foreign teardown neither stops nor waits for another owner's blocked IO")
        check(ProcessInfo.processInfo.systemUptime-foreignWaiting<0.5,"owner mismatch does not consume exit-drain timeout")
        check(!blockedOwner.finish(owner:primaryOwner,waitTimeout:0.01),"matching owner wait remains bounded while IO is stalled")
        ownerGate.release.signal();check(blockedOwner.finish(owner:primaryOwner,waitTimeout:2),"matching owner can finish draining after IO resumes")
        check(KleptonPewTrace.replayFile(blockedOwner.lastSavedURL!,expectedIdentity:identity).parity,"owner-scoped stop preserves ordinary complete prefix")

        let truncated=root.appendingPathComponent("truncated.pew.partial")
        let original=try Data(contentsOf:clean)
        try original.dropLast(17).write(to:truncated)
        check(!KleptonPewTrace.replayFile(truncated,expectedIdentity:effective).complete,"interrupted/truncated file cannot pass acceptance")
        let missingFooter=root.appendingPathComponent("missing-footer.pew.partial")
        let lines=String(data:original,encoding:.utf8)!.split(separator:"\n")
        try (lines.dropLast().joined(separator:"\n")+"\n").write(to:missingFooter,atomically:true,encoding:.utf8)
        check(!KleptonPewTrace.replayFile(missingFooter,expectedIdentity:effective).complete,"complete rows without footer remain incomplete")
        print("\(checks) asynchronous firing-capture checks passed: exact state/time bits, FIFO, opt-in readiness, bounded queue/storage/duration, clock changes, partial files, IO failures, producer ownership and stop/rearm. Synthetic traces only.")
        print("Evidence directory: \(root.path)")
    }
}
