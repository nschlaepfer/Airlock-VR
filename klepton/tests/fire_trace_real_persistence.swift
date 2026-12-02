import Foundation
import CryptoKit

// This composes actual persistence, Swift producer attribution, transport,
// OpenVR evaluation/query and native queue. Clock, hand observations, action
// manifest and publication decisions are controlled host fixtures, not play.
@main enum RealFirePersistenceTests {
    typealias C=KleptonFireTraceCollector
    typealias Capture=KleptonPewTraceCapture
    typealias Native=KleptonFireTraceNative
    typealias Frame=KleptonFireTraceFrame
    static var checks=0,clock=100.0
    static var activeGate:Gate?
    static var results=[[String:Any]]()
    static func check(_ ok:Bool,_ why:String){checks+=1;if !ok{fatalError(why)}}
    static func wait(_ why:String,_ test:()->Bool){let end=Date().addingTimeInterval(5);while !test(){if Date()>end{fatalError("timeout "+why)};usleep(2000)};checks+=1}
    static func sha(_ d:Data)->String{SHA256.hash(data:d).map{String(format:"%02x",$0)}.joined()}
    static func dict(_ x:Any?)->[String:Any]{x as! [String:Any]}
    static func number(_ x:Any?)->UInt64{if let s=x as? String{return UInt64(s)!};return (x as! NSNumber).uint64Value}
    static func rows(_ url:URL)throws->[[String:Any]]{try String(contentsOf:url,encoding:.utf8).split(separator:"\n").map{try JSONSerialization.jsonObject(with:Data($0.utf8)) as! [String:Any]}}
    static func nativeRows(_ url:URL)throws->[[String:Any]]{try rows(url).filter{$0["kind"] as? String=="native_event"}.map{let b=Data(base64Encoded:$0["payload"] as! String)!;check(sha(b)==$0["payload_sha256"] as? String,"actual encoded payload hash survives writer");return try JSONSerialization.jsonObject(with:b) as! [String:Any]}}
    final class Gate:@unchecked Sendable {let entered=DispatchSemaphore(value:0),release=DispatchSemaphore(value:0);func pause(){entered.signal();precondition(release.wait(timeout:.now()+8) == .success)};func wait(){precondition(entered.wait(timeout:.now()+5) == .success)}}
    final class Receiver:@unchecked Sendable {
        let lock=NSLock();var collector:C?,events=[Capture.LifecycleEvent]()
        func receive(_ e:Capture.LifecycleEvent){lock.lock();events.append(e);let c=collector;lock.unlock();c?.receive(e)}
    }
    final class ResultBox:@unchecked Sendable {
        let lock=NSLock();private var result:Native.MutationResult?
        func put(_ r:Native.MutationResult){lock.lock();result=r;lock.unlock()}
        var value:Native.MutationResult?{lock.lock();defer{lock.unlock()};return result}
    }
    final class Rig:@unchecked Sendable {
        let capture:Capture,collector:C,bridge:Native,receiver:Receiver,owner=UUID(),pew:URL,sidecar:URL
        let identity=KleptonPewTrace.Identity(sourceSHA256:String(repeating:"a",count:64),settingsSHA256:String(repeating:"b",count:64),build:"host_real_native_persistence_fixture")
        var models=[KleptonPewPew(),KleptonPewPew()]
        init(_ root:URL,_ name:String){
            let directory=root.appendingPathComponent(name);pew=directory.appendingPathComponent("pew");sidecar=directory.appendingPathComponent("native")
            let receiver=Receiver();self.receiver=receiver
            capture=Capture(directory:pew,origin:.syntheticFixture,lifecycle:{receiver.receive($0)})
            let digest=String(repeating:"c",count:64)
            let backend=C.Backend.live(identity:.init(encoderSchema:KleptonFireTraceNativeCodec.encoderSchema,
                nativeSourceSHA256:digest,nativeKitSHA256:digest,nativeBuildSHA256:digest,nativeProvenanceSHA256:digest))
            var limits=C.Limits();limits.drainGrace=2;limits.cleanupDuration=3
            collector=C(recorderLifetime:capture.recorderLifetime,directory:sidecar,recognizerDirectory:pew,backend:backend,limits:limits)
            bridge=Native(collector:collector);receiver.collector=collector
        }
        func start()throws->Native.FrameLease{
            try capture.arm(identity:identity)
            check(capture.beginIfReady(owner:owner,initialStates:models.map{$0.traceState()},gameReady:true),"opted-in recognizer starts")
            let lease=bridge.beginFrame(owner:owner)!
            wait("actual config snapshot drained"){
                var status=klvr_fire_trace_status()
                return klvr_fire_trace_get_status(lease.nativeEpoch,&status)==1 && status.accepted>=1 && status.queued==0
            }
            return lease
        }
        func op(_ hand:Int=1,reset:Bool=false)->Capture.AcceptedOperation {
            clock+=0.001
            if reset {models[hand].reset(at:clock);return capture.recordReset(owner:owner,hand:hand,time:clock,reason:"host_fixture_reset",after:models[hand].traceState())!}
            let sample=KleptonHandSample(),output=models[hand].update(sample,side:hand,scale:1,observedAt:clock,now:clock,context:1)
            return capture.recordUpdate(owner:owner,hand:hand,sample:sample,side:hand,scale:1,observedAt:clock,now:clock,context:1,output:output,after:models[hand].traceState())!
        }
        func publish(_ lease:Native.FrameLease?,_ frame:Frame.Snapshot?,down:Bool=false,hand:Int=1)->Native.MutationResult {
            var context=Self.context
            context.early = .init(enabled:true,poseReady:true,blocked:false,reserved:false,interrupted:false,competing:false,opticalFire:down,invalidateHistory:false)
            context.final=context.early
            return bridge.publish(hand:hand,buttons:UInt32(KL_OVRP_RAW_OPTICAL_FIRE_MODE)|(down ? UInt32(KL_OVRP_RAW_OPTICAL_FIRE):0),touches:0,
                indexTrigger:0,handTrigger:0,stickX:0,stickY:0,lease:lease,frame:frame,context:context)
        }
        static var context:Native.Context{.init(early:.init(enabled:true,poseReady:true,blocked:false,reserved:false,interrupted:false,competing:false,opticalFire:false,invalidateHistory:false),
            final:.init(enabled:true,poseReady:true,blocked:false,reserved:false,interrupted:false,competing:false,opticalFire:false,invalidateHistory:false),
            observation:.init(sourceFresh:true,hasCurrentPose:true,anchorTracked:true),source:.optical,scripted:true,synthetic:true)}
        func finish()->C.Outcome {
            check(capture.finish(waitTimeout:3),"recognizer file finalizes")
            wait("actual collector outcome"){!self.collector.status.outcomes.isEmpty}
            return collector.status.outcomes.last!
        }
    }
    static func query()->(Int32,Int32,Int32){var a:Int32=0,s:Int32=0,c:Int32=0;check(real_fire_query(1,&a,&s,&c)==0,"real Fire query returns success");return(a,s,c)}
    static func tick(){clock+=0.02;check(real_fire_tick(clock,1)==0,"real OpenVR evaluation returns success")}
    static func validatePair(_ rig:Rig,_ outcome:C.Outcome,complete:Bool)throws->[[String:Any]] {
        check(outcome.observationalComplete==complete,"paired completeness matches exact loss state: \(outcome.faults) \(outcome.producerIssues)")
        check(!outcome.replayEligible && outcome.nativeClosed && outcome.nativeDrained,"close/drain are observed, replay eligibility remains false")
        let file=try rows(outcome.url!),footer=file.last!,recognizer=try Data(contentsOf:rig.capture.lastSavedURL!)
        check(footer["kind"] as? String=="footer" && footer["observational_complete"] as? Bool==complete,"durable footer agrees with outcome")
        check(outcome.recognizer?.sha256==sha(recognizer) && outcome.recognizer?.bytes==UInt64(recognizer.count),"actual finalized recognizer digest/byte binding")
        check(dict(file.first!["session"])["session_id"] as? String==outcome.session.sessionID
            && dict(footer["session"])["session_id"] as? String==outcome.session.sessionID,"footer/header bind actual session ID")
        check(dict(file.first!["session"])["owner"] as? String==rig.owner.uuidString
            && dict(footer["session"])["owner"] as? String==rig.owner.uuidString,"footer/header bind actual capture owner")
        check(footer["producer_issues"] as? [String]==outcome.producerIssues && footer["faults"] as? [String]==outcome.faults,"durable footer includes exact observed issues/faults")
        let events=try nativeRows(outcome.url!)
        let ids=events.map{number($0["id"])}
        check(Set(ids).count==ids.count,"native event IDs never duplicate in persistence")
        let configID=number(footer["initial_config_record_id"])
        check(events.contains{$0["event_type"] as? String=="config" && number($0["id"])==configID},"footer initial config ID resolves to persisted real native snapshot")
        var operations=[UInt64:KleptonPewTrace.Operation]()
        for line in recognizer.split(separator:10) {
            if case .operation(let operation)=try JSONDecoder().decode(KleptonPewTrace.Record.self,from:Data(line)) {
                check(operations[operation.sequence]==nil,"recognizer operation sequence unique")
                operations[operation.sequence]=operation
            }
        }
        for event in events where event["event_type"] as? String=="producer_mutation" {
            let context=dict(dict(event["data"])["context"])
            let refs=context["refs"] as! [[String:Any]]
            for ref in refs where number(ref["status"])==UInt64(KLVR_FIRE_REF_SUPPLIED) {
                let tag=dict(ref["tag"]),sequence=number(tag["operation_sequence"])
                let operation=operations[sequence]
                check(operation != nil,"persisted native reference resolves to actual persisted recognizer operation")
                check(number(tag["hand"])==UInt64(operation!.hand)
                    && number(tag["kind"])==UInt64(operation!.kind == .update ? KL_OVRP_INPUT_OPERATION_UPDATE:KL_OVRP_INPUT_OPERATION_RESET),"persisted reference keeps recognizer operation hand/kind")
            }
        }
        check(events.allSatisfy{$0["native_epoch"] as? String==String(outcome.epoch!)},"every native record belongs to exact lifecycle epoch")
        results.append(["session":outcome.session.sessionID,"file":outcome.url!.path,"recognizer":rig.capture.lastSavedURL!.path,
            "complete":complete,"native_records":events.count,"faults":outcome.faults,"producer_issues":outcome.producerIssues])
        return events
    }
    static func main()throws {
        if CommandLine.arguments[1]=="--factory-only" {
            let factory=KleptonFireTraceIntegration.shared,expected=CommandLine.arguments[2]=="true"
            check(factory.canArm==expected,"actual unstamped factory admission matches expected before/after behavior")
            check(factory.collector.status.contexts==0 && factory.native.beginFrame(owner:UUID())==nil,"factory initialization creates no recording context")
            check(klvr_fire_trace_reserve(0).epoch==0,"actual native queue remains inactive")
            print("Factory canArm=\(factory.canArm) status=\(factory.status); actual unstamped native build, no capture arm.")
            return
        }
        check(!KleptonFireTraceIntegration.shared.canArm && KleptonFireTraceIntegration.shared.status.contains("available"),"actual unstamped factory refuses promised native recording")
        check(klvr_fire_trace_reserve(0).epoch==0,"factory inspection does not arm native queue")
        let root=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        check(real_fire_setup(CommandLine.arguments[2])==1,"actual native action module initializes with synthetic manifest")
        // Off mode reaches the same production transport with no admission,
        // files, extra control mutation or substituted packet.
        let dormant=Rig(root,"off")
        check(dormant.bridge.beginFrame(owner:dormant.owner)==nil,"off has no native lease")
        let before=real_fire_transport_calls()
        let a:Float=Float(bitPattern:0x80000000),b:Float=0.4,x:Float = -0.3,y:Float=0.7
        real_fire_direct_publish(1,0x00400200,0x100,a,b,x,y)
        var direct=kl_ovrp_input_packet();real_fire_packet(1,&direct)
        let off=dormant.bridge.publish(hand:1,buttons:0x00400200,touches:0x100,indexTrigger:a,handTrigger:b,stickX:x,stickY:y,lease:nil,frame:nil,context:Rig.context)
        var after=kl_ovrp_input_packet();real_fire_packet(1,&after)
        check(off.committed && off.nativeAppendResult==nil && real_fire_transport_calls()==before+1,"off wrapper commits once")
        check(after.controls.buttons==direct.controls.buttons && after.controls.touches==direct.controls.touches && after.controls.index_trigger.bitPattern==direct.controls.index_trigger.bitPattern && after.controls.hand_trigger.bitPattern==direct.controls.hand_trigger.bitPattern && after.controls.stick_x.bitPattern==direct.controls.stick_x.bitPattern && after.controls.stick_y.bitPattern==direct.controls.stick_y.bitPattern,"off controls exactly equal direct real transport")
        check(after.packet_revision==direct.packet_revision+1 && after.publication_tag_status==UInt32(KL_OVRP_INPUT_TAG_ABSENT),"off packet revision/tag semantics unchanged")
        check(!FileManager.default.fileExists(atPath:dormant.sidecar.path) && !FileManager.default.fileExists(atPath:dormant.pew.path),"off creates no capture files")
        for hand in 0...1{real_fire_direct_publish(Int32(hand),UInt32(KL_OVRP_RAW_OPTICAL_FIRE_MODE),0,0,0,0,0)}
        for _ in 0..<4{tick();_=query()}
        let normal=Rig(root,"complete"),lease=try normal.start()
        var frame=Frame(owner:normal.owner,hand:1)
        frame.didExecute(.inputRevision,accepted:normal.op(reset:true));frame.didExecute(.weaponRole,accepted:normal.op(reset:true))
        let press=normal.op();frame.didExecute(.update,accepted:press)
        check(normal.publish(lease,frame.snapshot(),down:true).nativeAppendResult==1,"accepted update reaches real producer append")
        var packet=kl_ovrp_input_packet();real_fire_packet(1,&packet)
        check(packet.publication_tag.operation_sequence==press.sequence && packet.publication_tag.capture_epoch==lease.nativeEpoch,"actual commit holds exact accepted update tag")
        var releaseFrame=Frame(owner:normal.owner,hand:1);let release=normal.op();releaseFrame.didExecute(.update,accepted:release)
        check(normal.publish(lease,releaseFrame.snapshot()).nativeAppendResult==1,"short-pull release appended")
        tick();let fire=query();check(fire.0==1 && fire.1==1,"actual native Fire consumes retained short pull")
        var early=Rig.context;early.final = .unknown
        check(normal.bridge.invalidate(hand:1,lease:lease,frame:releaseFrame.snapshot(),stage:.earlyInvalidation,context:early).nativeAppendResult==1,"early invalidation precedes its reset")
        let earlyReset=normal.op(reset:true);releaseFrame.didExecute(.overrideReset,accepted:earlyReset)
        check(normal.publish(lease,releaseFrame.snapshot()).nativeAppendResult==1,"early reset final publication appended")
        var finalFrame=Frame(owner:normal.owner,hand:1);let lastUpdate=normal.op();finalFrame.didExecute(.update,accepted:lastUpdate)
        var final=Rig.context;final.final = .init(enabled:true,poseReady:false,blocked:false,reserved:false,interrupted:false,competing:false,opticalFire:false,invalidateHistory:true)
        check(normal.bridge.invalidate(hand:1,lease:lease,frame:finalFrame.snapshot(),stage:.finalInvalidation,context:final).nativeAppendResult==1,"final invalidation precedes its reset")
        let lastReset=normal.op(reset:true);finalFrame.didExecute(.overrideReset,accepted:lastReset)
        check(normal.publish(lease,finalFrame.snapshot()).nativeAppendResult==1,"final reset publication appended")
        tick();_=query()
        let complete=normal.finish(),events=try validatePair(normal,complete,complete:true)
        let producers=events.filter{$0["event_type"] as? String=="producer_mutation"}
        check(producers.count==6,"all real producer mutations survive actual persistence")
        // Explicit immutable references rather than nearest timestamp joins.
        let expected=[press.sequence,release.sequence,release.sequence,earlyReset.sequence,lastUpdate.sequence,lastReset.sequence]
        for (event,sequence) in zip(producers,expected) {
            let body=dict(event["data"]),context=dict(body["context"]),tag=dict(dict(context["primary"])["tag"])
            check(number(tag["operation_sequence"])==sequence && number(tag["capture_epoch"])==lease.nativeEpoch,"persisted primary matches actual accepted sequence/epoch")
            check(number(dict(dict(body["committed"])["publication_tag"])["operation_sequence"])==sequence,"committed packet and producer reference agree")
        }
        let earlyContext=dict(dict(producers[2]["data"])["context"]),finalContext=dict(dict(producers[4]["data"])["context"])
        check(number(earlyContext["stage"])==1 && number(earlyContext["final_policy_known_mask"])==0,"early chronology does not invent final policy")
        check(number(finalContext["stage"])==2 && number(finalContext["attempted_mask"])==4,"final invalidation contains update but not subsequent reset")
        check(number(dict(dict(producers[5]["data"])["context"])["attempted_mask"])==12,"final publication contains executed update and reset")
        let evaluations=events.filter{$0["event_type"] as? String=="fire_evaluation"},queries=events.filter{$0["event_type"] as? String=="fire_query"}
        check(evaluations.count==2 && queries.count==2,"actual Fire evaluation and query events persisted")
        for query in queries {
            let body=dict(query["data"]),id=number(body["evaluation_id"])
            check(evaluations.contains{number($0["id"])==id && $0["native_epoch"] as? String==body["evaluation_epoch"] as? String},"native query references an exact persisted evaluation")
        }
        let sampled=dict((dict(evaluations[0]["data"])["hand"] as! [[String:Any]])[1]["sampled"])
        let provenance=dict(sampled["input_provenance"])
        check(number(dict(provenance["publication_tag"])["operation_sequence"])==release.sequence && number(dict(provenance["edge_origin_tag"])["operation_sequence"])==press.sequence,"real evaluation distinguishes release packet from consumed press origin")
        // Stop AFTER actual commit, before native append reservation: mutation
        // survives and sidecar is incomplete; producer fence delays footer.
        let stopped=Rig(root,"stop-after-commit"),stopLease=try stopped.start()
        var stopFrame=Frame(owner:stopped.owner,hand:1);stopFrame.didExecute(.update,accepted:stopped.op())
        let stopSnapshot=stopFrame.snapshot(),stopBox=ResultBox(),gate=Gate();activeGate=gate;real_fire_commit_hook(pauseHook)
        DispatchQueue.global().async{stopBox.put(stopped.publish(stopLease,stopSnapshot,down:true))}
        gate.wait();check(stopped.capture.finish(waitTimeout:3),"recognizer stops while transport wrapper paused")
        check(stopped.collector.status.producerPending==1 && stopped.collector.status.outcomes.isEmpty,"real collector cannot finalize before admitted producer returns")
        real_fire_commit_hook(nil);gate.release.signal();wait("post-commit producer returns"){stopBox.value != nil};activeGate=nil
        check(stopBox.value!.committed && stopBox.value!.nativeAppendResult==0,"stopped epoch refuses append without undoing actual control commit")
        wait("post-commit incomplete outcome"){!stopped.collector.status.outcomes.isEmpty}
        let stopOutcome=stopped.collector.status.outcomes[0];check(stopOutcome.producerIssues.contains("nativeAppendNotReserved"),"append refusal retained through actual collector")
        _=try validatePair(stopped,stopOutcome,complete:false)
        // Stop after actual queue reservation: inflight native record and Swift
        // producer both fence finalization, then drain into a complete pair.
        let inflight=Rig(root,"stop-with-native-inflight"),flightLease=try inflight.start()
        var flightFrame=Frame(owner:inflight.owner,hand:1);flightFrame.didExecute(.update,accepted:inflight.op())
        let flightSnapshot=flightFrame.snapshot(),flightBox=ResultBox(),flightGate=Gate();activeGate=flightGate
        klvr_fire_trace_test_after_producer_reserve(pauseHook)
        DispatchQueue.global().async{flightBox.put(inflight.publish(flightLease,flightSnapshot))}
        flightGate.wait();check(inflight.capture.finish(waitTimeout:3),"capture stops with actual queue reservation")
        var flightStatus=klvr_fire_trace_status()
        wait("native status read after stop"){klvr_fire_trace_get_status(flightLease.nativeEpoch,&flightStatus)==1}
        check(flightStatus.inflight==1 && flightStatus.active==0 && flightStatus.quiescent==0,"actual queue exposes pending reservation after stop")
        check(inflight.collector.status.producerPending==1 && inflight.collector.status.outcomes.isEmpty,"no premature durable footer for native inflight work")
        klvr_fire_trace_test_after_producer_reserve(nil);flightGate.release.signal();wait("reserved append finishes"){flightBox.value != nil};activeGate=nil
        check(flightBox.value!.committed && flightBox.value!.nativeAppendResult==1,"reserved pre-stop producer finishes exact epoch")
        wait("inflight complete outcome"){!inflight.collector.status.outcomes.isEmpty}
        _=try validatePair(inflight,inflight.collector.status.outcomes[0],complete:true)
        // Force real queue contention, not a fake loss counter/backend. The
        // API returns reserved even when finish drops; footer must report loss.
        let loss=Rig(root,"actual-queue-loss"),lossLease=try loss.start()
        var lossFrame=Frame(owner:loss.owner,hand:1);lossFrame.didExecute(.update,accepted:loss.op())
        klvr_fire_trace_test_hold_queue(1);let lost=loss.publish(lossLease,lossFrame.snapshot());klvr_fire_trace_test_hold_queue(0)
        check(lost.committed && lost.nativeAppendResult==1,"reserved is not persistence success")
        var lossStatus=klvr_fire_trace_status()
        wait("native status read after contention"){klvr_fire_trace_get_status(lossLease.nativeEpoch,&lossStatus)==1}
        check(lossStatus.dropped>=1,"actual queue drop counter observed")
        let lostOutcome=loss.finish();check(lostOutcome.faults.contains("nativeLoss"),"real native loss propagates into collector faults")
        _=try validatePair(loss,lostOutcome,complete:false)
        try JSONSerialization.data(withJSONObject:["checks":checks,"cases":results,"physical_acceptance":false,"replay_eligible":false,
            "fixture_boundary":"synthetic clock/tracking/manifest/publication intent; actual transport, native evaluation/query/queue and Swift persistence; build identity strings are deliberately synthetic and are not signed app provenance"],options:[.prettyPrinted,.sortedKeys]).write(to:root.appendingPathComponent("result.json"))
        print("\(checks) real native + real persistence composition checks passed; artifacts \(root.path). No game/device/replay claim.")
    }
    static let pauseHook:@convention(c) ()->Void = {activeGate!.pause()}
}
