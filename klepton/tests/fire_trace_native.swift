import Foundation

@main enum FireNativeTests {
    typealias Capture=KleptonPewTraceCapture
    typealias Native=KleptonFireTraceNative
    typealias Frame=KleptonFireTraceFrame
    static var checks=0,stopEpoch:UInt64=0
    static func check(_ ok:Bool,_ why:String){checks+=1;if !ok{fatalError(why)}}
    static func object(_ d:Data)->[String:Any] {try! JSONSerialization.jsonObject(with:d) as! [String:Any]}
    static func main()throws {
        let root=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(UUID().uuidString)
        let owner=UUID(),identity=KleptonPewTrace.Identity(sourceSHA256:String(repeating:"a",count:64),settingsSHA256:String(repeating:"b",count:64),build:"bridge-synthetic")
        var collector:KleptonFireTraceCollector?
        let capture=Capture(directory:root,lifecycle:{event in _=collector?.session.receive(event)})
        let synthetic=String(repeating:"a",count:64)
        let backend=KleptonFireTraceCollector.Backend.live(identity:.init(encoderSchema:KleptonFireTraceNativeCodec.encoderSchema,
            nativeSourceSHA256:synthetic,nativeKitSHA256:synthetic,nativeBuildSHA256:synthetic,nativeProvenanceSHA256:synthetic))
        collector = .init(lifetime:capture.recorderLifetime,backend:backend)
        let c=collector!,bridge=Native(collector:c)
        var models=[KleptonPewPew(),KleptonPewPew()]
        func start()throws->Native.FrameLease {
            try capture.arm(identity:identity)
            check(capture.beginIfReady(owner:owner,initialStates:models.map{$0.traceState()},gameReady:true),"actual recognizer capture starts")
            return bridge.beginFrame(owner:owner)!
        }
        func op(_ hand:Int,_ reset:Bool,_ now:Double)->Capture.AcceptedOperation? {
            if reset {models[hand].reset(at:now);return capture.recordReset(owner:owner,hand:hand,time:now,reason:"bridge_fixture",after:models[hand].traceState())}
            let s=KleptonHandSample(),o=models[hand].update(s,side:hand,scale:1,observedAt:now,now:now,context:1)
            return capture.recordUpdate(owner:owner,hand:hand,sample:s,side:hand,scale:1,observedAt:now,now:now,context:1,output:o,after:models[hand].traceState())
        }
        func drain(_ e:UInt64)->[[String:Any]] {
            var rows=[[String:Any]]()
            for _ in 0..<128 {
                switch backend.read(e) {case .event(let v):check(v.epoch==e,"read exact epoch");rows.append(object(v.payload))
                case .empty:return rows;case .busy:continue;case .failure(let f):fatalError("unexpected read failure \(f)")}
            };fatalError("drain bound")
        }
        func end(_ lease:Native.FrameLease) {
            check(capture.finish(waitTimeout:3),"recorder fixture closes")
            _=drain(lease.nativeEpoch)
            if case .status(let s)=backend.status(lease.nativeEpoch){check(s.drained,"real native queue drained")}else{fatalError("status")}
            check(backend.close(lease.nativeEpoch),"real native epoch closes")
        }
        let negativeZero=Float(bitPattern:0x80000000),nan=Float(bitPattern:0x7fc12345)
        var ctx=Native.Context(early:.init(opticalFire:true,invalidateHistory:false),final:.init(opticalFire:false,invalidateHistory:true),
            observation:.init(sourceFresh:true,hasCurrentPose:false),source:.optical,synthetic:true)
        func publish(_ hand:Int,_ lease:Native.FrameLease?,_ frame:Frame.Snapshot?)->Native.MutationResult {
            bridge.publish(hand:hand,buttons:0xfedcba98,touches:0x87654321,indexTrigger:negativeZero,handTrigger:nan,
                stickX:Float(bitPattern:1),stickY:Float.infinity,lease:lease,frame:frame,context:ctx)
        }
        fire_native_test_reset();check(bridge.beginFrame(owner:owner)==nil,"off creates no frame lease")
        check(publish(0,nil,nil).committed,"off still publishes")
        check(bridge.invalidate(hand:0,lease:nil,frame:nil,stage:.earlyInvalidation,context:ctx).committed,"off still invalidates")
        check(fire_native_test_calls()==2 && fire_native_test_tagged(0)==0 && fire_native_test_tagged(1)==0,"off one call per mutation, nil tags")
        check(fire_native_test_kind(0)==1 && fire_native_test_kind(1)==2,"transport ordering unchanged")
        var lease=try start();check(bridge.beginFrame(owner:UUID())==nil,"foreign owner has no lease")
        let missing=KleptonFireTraceCollector.Backend.live(identity:.init(encoderSchema:KleptonFireTraceNativeCodec.encoderSchema))
        check(missing.begin(lease.session)==nil && missing.snapshot(lease.nativeEpoch)==0,"missing static identity refuses native ABI admission")
        if case .failure(.unavailable)=missing.read(lease.nativeEpoch){checks+=1}else{fatalError("unqualified read")}
        for hand in 0...1 {
            var frame=Frame(owner:owner,hand:hand)
            frame.didExecute(.inputRevision,accepted:op(hand,true,1))
            frame.didExecute(.weaponRole,accepted:op(hand,true,2))
            frame.didExecute(.update,accepted:op(hand,false,3))
            let before=frame.snapshot(),calls=fire_native_test_calls()
            var early=ctx;early.final = .unknown
            check(bridge.invalidate(hand:hand,lease:lease,frame:before,stage:.earlyInvalidation,context:early).nativeAppendResult==1,"early invalidation appended")
            frame.didExecute(.overrideReset,accepted:op(hand,true,4))
            check(publish(hand,lease,frame.snapshot()).nativeAppendResult==1,"final publication appended")
            check(fire_native_test_calls()==calls+2 && fire_native_test_tagged(calls)==1 && fire_native_test_tagged(calls+1)==1,"one tagged transport each")
            let rows=drain(lease.nativeEpoch);check(rows.count==2,"two mutation records")
            let e=rows[0]["data"] as! [String:Any],f=rows[1]["data"] as! [String:Any]
            let ec=e["context"] as! [String:Any],fc=f["context"] as! [String:Any]
            check((e["committed"] as! [String:Any])["fire_press_time_bits"] as? String=="7ff8000012345678","committed invalidation NaN payload preserved")
            check((ec["attempted_mask"] as! NSNumber).uint32Value==7 && (fc["attempted_mask"] as! NSNumber).uint32Value==15,"snapshots keep actual reset/update chronology")
            check((ec["final_policy_known_mask"] as! NSNumber).uint32Value==0,"early final policy stays unknown")
            let committed=f["committed"] as! [String:Any],raw=committed["controls"] as! [String:Any]
            check(raw["index_trigger_bits"] as? String=="80000000" && raw["hand_trigger_bits"] as? String=="7fc12345","negative zero/NaN preserved")
            check(raw["stick_x_bits"] as? String=="00000001" && raw["stick_y_bits"] as? String=="7f800000","subnormal/infinity preserved")
            check((raw["buttons"] as! NSNumber).uint32Value==0xfedcba98 && (raw["touches"] as! NSNumber).uint32Value==0x87654321,"exact integer controls")
            check(committed["fire_press_time_bits"] as? String=="3ff0123456789abc","original C time bits preserved")
        }
        // Refused acceptance never substitutes an earlier accepted operation.
        var failed=Frame(owner:owner,hand:0);failed.didExecute(.update,accepted:op(0,false,5));failed.didExecute(.overrideReset,accepted:nil)
        let n=fire_native_test_calls();check(publish(0,lease,failed.snapshot()).nativeAppendResult==1,"unaccepted primary remains diagnosable")
        check(fire_native_test_tagged(n)==0,"failed primary gives transport nil tag")
        var rows=drain(lease.nativeEpoch),data=rows[0]["data"] as! [String:Any]
        check((data["not_accepted_mask"] as! NSNumber).uint32Value==8,"failed override explicitly recorded")
        var broken=Frame(owner:owner,hand:0);let update=op(0,false,6)!
        broken.didExecute(.update,accepted:update);broken.didExecute(.inputRevision,accepted:op(0,true,7))
        check(publish(0,lease,broken.snapshot()).nativeAppendResult==1,"invalid chronology still appends diagnostic")
        rows=drain(lease.nativeEpoch);data=rows[0]["data"] as! [String:Any]
        check((data["supplied_mask"] as! NSNumber).uint32Value==0 && c.issues.contains(.chronologyInvalid),"invalid chronology has no valid associations")
        c.refuseAdmission=true;let refused=fire_native_test_calls();_=publish(0,lease,failed.snapshot());c.refuseAdmission=false
        check(fire_native_test_calls()==refused+1 && fire_native_test_tagged(refused)==0,"admission refusal never skips control")
        var valid=Frame(owner:owner,hand:0);valid.didExecute(.update,accepted:op(0,false,8))
        let foreign=fire_native_test_calls();_=publish(0,lease,Frame(owner:UUID(),hand:0).snapshot())
        check(fire_native_test_calls()==foreign+1 && fire_native_test_tagged(foreign)==0 && c.issues.last == .refusedReference,"foreign frame cannot attribute or suppress control")
        fire_native_test_corrupt_next_tag();check(publish(0,lease,valid.snapshot()).nativeAppendResult == -3,"real append refuses mismatched committed tag")
        check(c.issues.last == .refusedReference && c.issued==c.ended,"append refusal ends exact ticket with incomplete issue")
        // Native stop during commit is diagnosed after commit, without changing it.
        stopEpoch=lease.nativeEpoch;fire_native_test_hook(stopDuringCommit)
        check(publish(0,lease,valid.snapshot()).committed,"stop race retains commit")
        fire_native_test_hook(nil);check(c.issues.last == .nativeAppendNotReserved && c.issued==c.ended,"stop race reports exact refused append before ticket ends")
        let old=lease,oldReset=op(0,true,9)!;end(lease);lease=try start()
        let stale=fire_native_test_calls();_=publish(0,old,valid.snapshot())
        check(fire_native_test_calls()==stale+1 && fire_native_test_tagged(stale)==0,"stale frame never borrows rearmed epoch")
        var mixed=Frame(owner:owner,hand:0);mixed.didExecute(.inputRevision,accepted:oldReset);mixed.didExecute(.update,accepted:op(0,false,10))
        check(publish(0,lease,mixed.snapshot()).nativeAppendResult==1,"refs independently qualify current lease")
        rows=drain(lease.nativeEpoch);data=rows[0]["data"] as! [String:Any]
        check((data["not_accepted_mask"] as! NSNumber).uint32Value==1 && (data["supplied_mask"] as! NSNumber).uint32Value==4,"foreign prior reset refused without losing current update")
        ctx.source = .controllerUnattributed;check(publish(1,lease,nil).nativeAppendResult==1,"non-optical source may publish without optical refs")
        _=drain(lease.nativeEpoch)
        let configID=backend.snapshot(lease.nativeEpoch);check(configID>0,"ordered config facade uses C API")
        if case .event(let config)=backend.read(lease.nativeEpoch) {
            check(config.id==configID && config.config?.identityStatus==2 && config.config?.generation==10,"typed config metadata comes from same copied event")
        }else{fatalError("config event")}
        end(lease)
        // Explicit encoding coverage for all preexisting event variants.
        for kind:UInt32 in [1,2,3] {
            var event=klvr_fire_trace_event();fire_native_test_event(kind,&event)
            let encoded=try KleptonFireTraceNativeCodec.encode(event),row=object(encoded),body=row["data"] as! [String:Any]
            check(row["identity_complete"] as? Bool==false && row["native_epoch"] as? String=="8","no replay completeness inferred")
            check(encoded.count<65536,"bounded explicit JSON")
            if kind==1 {
                check(body["now_bits"] as? String=="7ff8000012345678","evaluation NaN payload bits")
                let hands=body["hand"] as! [[String:Any]],sample=hands[1]["sampled"] as! [String:Any],p=sample["input_provenance"] as! [String:Any]
                check(p["packet_revision"] as? String==String(UInt64.max-1),"64-bit revision exact, not JSON floating point")
            } else if kind==2 {check(body["update_time_bits"] as? String=="80000000" && body["evaluation_id"] as? String==String(UInt64.max-3),"query bits and IDs exact")}
            else {
                let i=body["identity"] as! [String:Any]
                check(i["manifest_sha256"] as? String=="000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f","explicit per-generation digest")
                check(i["binding_hash_available"] as? Bool==false,"absent digest not claimed available")
                event.data.config.binding_count=33
                do {_=try KleptonFireTraceNativeCodec.encode(event);fatalError("bad config accepted")}catch{checks+=1}
            }
            event.kind=99;do {_=try KleptonFireTraceNativeCodec.encode(event);fatalError("unknown kind accepted")}catch{checks+=1}
        }
        check(c.issued==c.ended,"every admitted mutation ended once")
        print("\(checks) native Swift bridge checks; actual queue/C ABI, fixture transport/collector; no game/device.")
    }
    static let stopDuringCommit:@convention(c) ()->Void = {_=klvr_fire_trace_stop(stopEpoch)}
}
