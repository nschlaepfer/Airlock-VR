import Foundation
import simd

// Host-only cross-language join. Anatomy uses the independently attributed
// Valve reference fixture from pew_trace.swift (ValveSoftware/steamvr_unity_plugin,
// BSD-3-Clause). The publication adapter below is synthetic: this does not wire
// Controllers, record action queries, or establish game/device delivery.
@main enum FireProvenanceJoinTests {
    static let parents=[-1,0,1,2,3,4,1,6,7,8,9,1,11,12,13,14,1,16,17,18,19,1,21,22,23,24,0,0,0,0,0]
    static var checks=0,failures=0
    static func check(_ ok:Bool,_ why:String) {
        checks+=1;if !ok {failures+=1;if failures<16 {print("FAIL: \(why)")}}
    }
    static func read(_ name:String,_ source:String)throws->[[[Float]]] {
        let marker="kRef\(name)[2][31][7] = {"
        guard let start=source.range(of:marker),let end=source.range(of:"};",range:start.upperBound..<source.endIndex) else {throw CocoaError(.coderInvalidValue)}
        let body=String(source[start.upperBound..<end.lowerBound])
        let regex=try NSRegularExpression(pattern:#"[-+]?[0-9]*\.?[0-9]+(?:[eE][-+]?[0-9]+)?(?=f)"#)
        let rows=body.components(separatedBy:"\n").compactMap {line->[Float]? in
            let matches=regex.matches(in:line,range:NSRange(line.startIndex...,in:line))
            if matches.isEmpty{return nil}
            precondition(matches.count==7)
            return matches.map{Float(String(line[Range($0.range,in:line)!]))!}
        }
        precondition(rows.count==62)
        return [Array(rows[..<31]),Array(rows[31...])]
    }
    static func model(_ open:[[Float]],_ fist:[[Float]],index:Float)->[SIMD3<Float>] {
        var p=[SIMD3<Float>](repeating:.zero,count:31)
        var q=[simd_quatf](repeating:simd_quatf(angle:0,axis:SIMD3(1,0,0)),count:31)
        for i in 0..<31 {
            let t:Float=(6...10).contains(i) ? index:(11...25).contains(i) ? 1:0
            let a=open[i],b=fist[i]
            let local=SIMD3(a[0],a[1],a[2])*(1-t)+SIMD3(b[0],b[1],b[2])*t
            let rotation=simd_slerp(simd_quatf(vector:SIMD4(a[3],a[4],a[5],a[6])),simd_quatf(vector:SIMD4(b[3],b[4],b[5],b[6])),t)
            let parent=parents[i]
            if parent<0 {p[i]=local;q[i]=rotation}
            else {p[i]=p[parent]+q[parent].act(local);q[i]=q[parent]*rotation}
        }
        return p
    }
    struct Binding {
        let session:String, owner:UUID, identity:KleptonPewTrace.Identity, epoch:UInt64
        init(_ token:KleptonPewTraceCapture.AcceptedOperation,_ epoch:UInt64) {
            session=token.sessionID;owner=token.owner;identity=token.identity;self.epoch=epoch
        }
        func tag(_ token:KleptonPewTraceCapture.AcceptedOperation,hand:Int)->kl_ovrp_input_operation_tag? {
            guard epoch>0,token.sessionID==session,token.owner==owner,token.identity==identity,
                  token.hand==hand,(0...1).contains(hand),token.sequence>0 else{return nil}
            return kl_ovrp_input_operation_tag(capture_epoch:epoch,operation_sequence:token.sequence,
                hand:UInt32(hand),kind:UInt32(token.kind == .update ? KL_OVRP_INPUT_OPERATION_UPDATE:KL_OVRP_INPUT_OPERATION_RESET))
        }
    }
    static func main()throws {
        precondition(CommandLine.arguments.count==3)
        let asset=try String(contentsOfFile:CommandLine.arguments[1],encoding:.utf8)
        let open=try read("Open",asset),fist=try read("Fist",asset)
        func sample(_ hand:Int,_ fraction:Float)->KleptonHandSample {
            let points=model(open[hand],fist[hand],index:fraction)
            var raw=[Float](repeating:0,count:182)
            for i in 1..<26 {let p=points[i]+SIMD3<Float>(1.234567,0.456789,-0.987654);raw.replaceSubrange(i*7..<(i*7+7),with:[p.x,p.y,p.z,0,0,0,1])}
            return KleptonHandSample(joints:.init(poses:raw,valid:KleptonHandJoints.mask,tracked:KleptonHandJoints.mask))
        }
        let directory=URL(fileURLWithPath:CommandLine.arguments[2]).appendingPathComponent(UUID().uuidString,isDirectory:true)
        let identity=KleptonPewTrace.Identity(sourceSHA256:String(repeating:"a",count:64),settingsSHA256:String(repeating:"b",count:64),build:"synthetic_provenance_join",platform:"macOS_host_fixture",compiler:"current_host_swift")
        let capture=KleptonPewTraceCapture(directory:directory,origin:.syntheticFixture,clock:{1000})
        let owner=UUID();var models=[KleptonPewPew(),KleptonPewPew()],time=1.0
        for _ in 0..<12 {time+=0.02;for hand in 0...1 {_=models[hand].update(sample(hand,0),side:hand,scale:1,observedAt:time,now:time+0.03,context:1)}}
        test_provenance_join_reset()
        try capture.arm(identity:identity)
        check(capture.beginIfReady(owner:owner,initialStates:models.map{$0.traceState()},gameReady:true),"begin exact recognizer capture")
        var binding:Binding?,tokens=[KleptonPewTraceCapture.AcceptedOperation](),press=[kl_ovrp_input_packet?](repeating:nil,count:2)
        func step(_ hand:Int,_ fraction:Float)->kl_ovrp_input_packet {
            time+=0.02;let value=sample(hand,fraction)
            let output=models[hand].update(value,side:hand,scale:1,observedAt:time,now:time+0.03,context:1)
            guard let token=capture.recordUpdate(owner:owner,hand:hand,sample:value,side:hand,scale:1,observedAt:time,now:time+0.03,context:1,output:output,after:models[hand].traceState()) else{fatalError("update was not accepted")}
            tokens.append(token);if binding==nil {binding=Binding(token,41)}
            var tag=binding!.tag(token,hand:hand)!,packet=kl_ovrp_input_packet()
            let buttons=UInt32(KL_OVRP_RAW_OPTICAL_FIRE_MODE)|(output.pressed ? UInt32(KL_OVRP_RAW_OPTICAL_FIRE):0)
            test_provenance_join_clock(100+time)
            check(kl_ovrp_set_controller_input_traced(Int32(hand),buttons,0,0,0,0,0,&tag,&packet)==1,"actual C publication commits")
            check(packet.publication_tag.operation_sequence==token.sequence && packet.publication_tag.capture_epoch==41 && packet.publication_tag.hand==UInt32(hand),"accepted recognizer token labels exact C packet")
            if output.pressed && press[hand]==nil {press[hand]=packet}
            return packet
        }
        for hand in 0...1 {
            for _ in 0..<6 {_=step(hand,0)};for _ in 0..<4 {_=step(hand,0.5)}
            check(press[hand] != nil,"independent anatomy fixture actually produced an admitted press")
            let edge=press[hand]!,held=step(hand,0.5)
            check(held.packet_revision>edge.packet_revision && held.edge_origin_revision==edge.packet_revision,"held publication retains original edge revision")
            check(held.edge_origin_tag.operation_sequence==edge.publication_tag.operation_sequence && held.fire_press_time.bitPattern==edge.fire_press_time.bitPattern,"held publication cannot renew original operation or clock")
            let released=step(hand,0);test_provenance_join_clock(100+time+0.011)
            var snapshot=kl_ovrp_input_snapshot();check(kl_ovrp_controller_input_snapshot(Int32(hand),&snapshot)==1,"host pose-presence fixture remains explicit")
            check(snapshot.published.packet_revision==released.packet_revision && snapshot.published.edge_origin_revision==edge.packet_revision,"sampled released packet differs from original press packet")
            check(snapshot.effective.buttons&UInt32(KL_OVRP_RAW_OPTICAL_FIRE)==0 && snapshot.published.edge_origin_tag.operation_sequence==edge.publication_tag.operation_sequence,"released controls retain earlier press provenance without claiming a held level")
            check(abs(snapshot.fire_press_age-(100+time+0.011-edge.fire_press_time))<0.000000003,"age uses actual C transport clock, independent from Swift observation time")
            check(binding!.tag(tokens.last!,hand:1-hand)==nil,"wrong-hand join rejected before native conversion")
            models[hand].reset(at:time+0.04)
            let token=capture.recordReset(owner:owner,hand:hand,time:time+0.04,reason:"synthetic_reset",after:models[hand].traceState())!
            tokens.append(token);var tag=binding!.tag(token,hand:hand)!,invalidated=kl_ovrp_input_packet()
            check(kl_ovrp_invalidate_optical_fire_traced(Int32(hand),&tag,&invalidated)==1,"reset-related invalidation commits independently")
            check(invalidated.packet_revision==released.packet_revision+1 && invalidated.mutation_kind==UInt32(KL_OVRP_INPUT_MUTATION_INVALIDATE),"invalidation without another publication has its own revision")
            check(invalidated.publication_tag.operation_sequence==token.sequence && invalidated.edge_origin_tag.operation_sequence==edge.publication_tag.operation_sequence && invalidated.fire_press_time.isNaN,"reset operation and cancelled original edge remain distinct")
        }
        check(capture.finish(waitTimeout:2),"bounded capture drains")
        let saved=capture.lastSavedURL!,rows=try KleptonPewTrace.decodeJSONLines(Data(contentsOf:saved))
        let operations=rows.compactMap {r->KleptonPewTrace.Operation? in if case .operation(let op)=r{return op};return nil}
        check(operations.count==tokens.count,"every accepted tag has a saved operation in this successful fixture")
        for (token,op) in zip(tokens,operations) {check(token.sequence==op.sequence && token.hand==op.hand && token.kind==op.kind,"native referenced operation survives recognizer serialization")}
        check(KleptonPewTrace.replayFile(saved,expectedIdentity:identity).parity,"recognizer trace remains independently replayable")
        let old=tokens[0],oldBinding=binding!
        try capture.arm(identity:identity);check(capture.beginIfReady(owner:owner,initialStates:models.map{$0.traceState()},gameReady:true),"replacement capture starts without altering controls")
        let value=sample(0,0);time+=0.1;let output=models[0].update(value,side:0,scale:1,observedAt:time,now:time+0.03,context:1)
        let fresh=capture.recordUpdate(owner:owner,hand:0,sample:value,side:0,scale:1,observedAt:time,now:time+0.03,context:1,output:output,after:models[0].traceState())!
        let nextBinding=Binding(fresh,42)
        check(oldBinding.tag(fresh,hand:0)==nil && nextBinding.tag(old,hand:0)==nil,"old and replacement session namespaces never retag one another")
        check(capture.finish(waitTimeout:2),"replacement fixture drained")
        check(capture.recordUpdate(owner:owner,hand:0,sample:value,side:0,scale:1,observedAt:time,now:time+0.03,context:1,output:output,after:models[0].traceState())==nil,"stopped capture yields no new operation tag")
        var untagged=kl_ovrp_input_packet();check(kl_ovrp_set_controller_input_traced(0,0,0,0,0,0,0,nil,&untagged)==1 && untagged.publication_tag_status==UInt32(KL_OVRP_INPUT_TAG_ABSENT),"untagged control publication still works explicitly")
        print("\(checks) cross-language provenance checks; \(failures) failures; recognizer/C transport only, no consumer/game/device capture.")
        if failures>0 {exit(1)}
    }
}
