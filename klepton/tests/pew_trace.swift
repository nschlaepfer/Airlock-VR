import Foundation
import simd

// Independent anatomy fixture: consume the existing Valve reference asset,
// never generate flexion using the recognizer's own handedness convention.
// Source data: ValveSoftware/steamvr_unity_plugin, BSD-3-Clause; converted by
// runtime/openvr/tools/gen_hand_poses.py into OpenVR's right-handed space.
@main enum PewTraceTests {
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
    static func main()throws {
        precondition(CommandLine.arguments.count==3)
        let directory=URL(fileURLWithPath:CommandLine.arguments[2]);try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let asset=try String(contentsOfFile:CommandLine.arguments[1],encoding:.utf8)
        let open=try read("Open",asset),fist=try read("Fist",asset)
        func sample(_ hand:Int,_ fraction:Float)->KleptonHandSample {
            let points=model(open[hand],fist[hand],index:fraction)
            var raw=[Float](repeating:0,count:182)
            for i in 1..<26 {let p=points[i]+SIMD3<Float>(1.234567,0.456789,-0.987654);raw.replaceSubrange(i*7..<(i*7+7),with:[p.x,p.y,p.z,0,0,0,1])}
            return KleptonHandSample(joints:.init(poses:raw,valid:KleptonHandJoints.mask,tracked:KleptonHandJoints.mask))
        }
        let identity=KleptonPewTrace.Identity(sourceSHA256:String(repeating:"1",count:64),settingsSHA256:String(repeating:"2",count:64),build:"synthetic_75_state_test",platform:"synthetic_fixture",compiler:"current_host_swift")
        let context:UInt64=0xfedcba9876543210
        var models=[KleptonPewPew(),KleptonPewPew()]
        for hand in 0...1 {for i in 1...12 {let t=1+Double(i)*0.01;_=models[hand].update(sample(hand,0),side:hand,scale:1,observedAt:t,now:t+0.03,context:context)}}
        _=models[0].update(sample(0,0.5),side:0,scale:1,observedAt:1.14,now:1.17,context:context)
        models[1].reset(at:1.195)
        let initial=models.map{$0.traceState()}
        check(initial[0].armed && initial[0].pressSince != nil && initial[0].previousGeometry != nil,"mid-pull initial state is nonzero")
        check(initial[1].cutoff != nil && initial[1].context?.bits==context,"other initial hand has a real reset fence and full UInt64 context")
        let unchanged=models.map{$0.traceState()};check(initial==unchanged,"snapshot reads do not mutate gameplay")
        let round=try JSONDecoder().decode([KleptonPewPew.TraceState].self,from:JSONEncoder().encode(initial))
        check(round==initial,"all initial state bits roundtrip")
        for i in 0...1 {check(try KleptonPewPew(replaying:round[i]).traceState()==initial[i],"initial restoration covers every private field")}
        var records=[KleptonPewTrace.Record.header(.init(identity:identity,initialStates:initial))]
        var sequence:UInt64=0,pressed=0
        func update(_ hand:Int,_ value:KleptonHandSample,_ observed:Double,_ now:Double,side:Int?=nil,scale:Float=1,ctx:UInt64?=nil) {
            let actualSide=side ?? hand,actualContext=ctx ?? context
            let o=models[hand].update(value,side:actualSide,scale:scale,observedAt:observed,now:now,context:actualContext)
            sequence+=1
            let op=KleptonPewTrace.Operation.update(sequence:sequence,hand:hand,sample:value,side:actualSide,scale:scale,
                observedAt:observed,now:now,context:actualContext,output:o,after:models[hand].traceState())
            records.append(.operation(op));if o.pressed {pressed+=1}
        }
        func reset(_ hand:Int,_ time:Double,_ reason:KleptonPewTrace.ResetReason) {
            models[hand].reset(at:time);sequence+=1
            records.append(.operation(.reset(sequence:sequence,hand:hand,time:time,reason:reason.rawValue,after:models[hand].traceState())))
        }
        update(0,sample(0,0.5),1.16,1.19)
        update(1,sample(1,0),1.18,1.21)
        update(0,sample(0,0.5),1.20,1.23)
        update(0,sample(0,0.5),1.24,1.24)
        // Thirty milliseconds of original processing lag changes this actual
        // render-gap recovery decision: .17s versus .14s when clocks collapse.
        update(0,sample(0,0.5),1.38,1.41)
        reset(0,1.43,.roomBlocked)
        for hand in 0...1 {for i in 0..<12 {let t=1.45+Double(i)*0.02;update(hand,sample(hand,0),t,t+0.03)}}
        var partial=sample(0,0.5);partial.indexDistal=nil;partial.trackedJointMask! &= ~(1<<9)
        update(0,partial,1.71,1.74);update(0,partial,1.73,1.76)
        update(0,partial,1.73,1.77) // Same anchor, another real consumer call.
        update(0,sample(0,0),1.75,1.78)
        reset(1,1.80,.weaponRoleChanged)
        update(1,sample(1,0.5),1.81,1.84,ctx:context+1)
        var missing=sample(0,0);missing.thumb=nil;missing.fingers[0].tip=nil
        update(0,missing,1.84,1.87)
        var special=KleptonHandSample();special.wrist=SIMD3<Float>(Float(bitPattern:0x80000000),Float(bitPattern:0x7fc01234),.infinity)
        let boxed=KleptonPewTrace.Sample(special)
        let unboxed=try JSONDecoder().decode(KleptonPewTrace.Sample.self,from:JSONEncoder().encode(boxed)).value()
        check(unboxed.wrist!.x.bitPattern==0x80000000 && unboxed.wrist!.y.bitPattern==0x7fc01234,"negative zero and NaN payload preserve consumed input bits")
        update(0,special,1.89,Double(bitPattern:0x7ff8000000000012),scale:Float(bitPattern:0x7fc04321))
        reset(0,Double(bitPattern:0x7ff8000000001234),.external)
        update(0,KleptonHandSample(),-0.0,1.93,side:-1)
        records.append(.footer(.init(lastSequence:sequence,operationCount:sequence,droppedOperations:0,complete:true,reason:"test_complete")))
        check(pressed>0,"trace contains actual admitted production presses")
        func encode(_ rows:[KleptonPewTrace.Record])throws->Data {
            let e=JSONEncoder();e.outputFormatting=[.sortedKeys]
            var data=Data();for row in rows {data.append(try e.encode(row));data.append(10)};return data
        }
        let data=try encode(records),decoded=try KleptonPewTrace.decodeJSONLines(data)
        check(decoded==records,"all operation fields, missing values, exact times and snapshots survive disk format")
        let result=KleptonPewTrace.replay(decoded,expectedIdentity:identity)
        check(result.complete && result.parity && result.operations==Int(sequence),"exact production update/reset decisions and state replay from one initial restore")
        check(result.declaredOrigin == .syntheticFixture,"default trace constructors declare synthetic provenance")
        var declaredDevice=records
        declaredDevice[0] = .header(.init(identity:identity,initialStates:initial,origin:.deviceARKit))
        let deviceRows=try KleptonPewTrace.decodeJSONLines(encode(declaredDevice))
        let deviceDeclaration=KleptonPewTrace.replay(deviceRows,expectedIdentity:identity)
        check(deviceDeclaration.parity && deviceDeclaration.declaredOrigin == .deviceARKit,"explicit device declaration roundtrips as metadata, not physical attestation")
        let file=directory.appendingPathComponent("synthetic-pew75.jsonl");try data.write(to:file)
        check(KleptonPewTrace.replayFile(file,expectedIdentity:identity).parity,"file replay succeeds only after complete finalized trace")
        var hostIdentity=identity;hostIdentity.platform="macOS_host_replay";hostIdentity.compiler="different_target";hostIdentity.build="host_test"
        check(KleptonPewTrace.replay(records,expectedIdentity:hostIdentity).parity,"platform and build metadata allow intended cross-device replay")
        var collapsed=records
        for i in collapsed.indices {if case .operation(var o)=collapsed[i],var u=o.update {u.now=u.observedAt;o.update=u;collapsed[i] = .operation(o)}}
        let collapsedResult=KleptonPewTrace.replay(collapsed,expectedIdentity:identity)
        check(collapsedResult.complete && !collapsedResult.parity && collapsedResult.outputMismatches>0,"30ms original-lag negative control changes actual decisions when clocks collapse")
        var fresh=records;fresh[0] = .header(.init(identity:identity,initialStates:[KleptonPewPew().traceState(),KleptonPewPew().traceState()]))
        check(!KleptonPewTrace.replay(fresh,expectedIdentity:identity).parity,"arbitrary-start state cannot silently become empty startup")
        var wrong=identity;wrong.sourceSHA256=String(repeating:"3",count:64)
        check(!KleptonPewTrace.replay(records,expectedIdentity:wrong).complete,"wrong current source identity refused")
        wrong=identity;wrong.settingsSHA256=String(repeating:"4",count:64)
        check(!KleptonPewTrace.replay(records,expectedIdentity:wrong).complete,"wrong current settings identity refused")
        var altered=records
        if case .operation(var op)=altered[1] {op.after.armed=false;op.after.cutoff = .init(10000);altered[1] = .operation(op)}
        let changed=KleptonPewTrace.replay(altered,expectedIdentity:identity)
        check(changed.complete && !changed.parity && changed.stateMismatches==1 && changed.outputMismatches==0 && changed.mismatchSequences==[1],"post-state corruption is detected but NEVER restored into later execution")
        var absent=records;absent.remove(at:2)
        check(!KleptonPewTrace.replay(absent,expectedIdentity:identity).complete,"missing operation makes replay incomplete")
        var duplicate=records;duplicate.insert(records[1],at:2)
        check(!KleptonPewTrace.replay(duplicate,expectedIdentity:identity).complete,"duplicate sequence makes replay incomplete")
        var reversed=records;reversed.swapAt(1,2)
        check(!KleptonPewTrace.replay(reversed,expectedIdentity:identity).complete,"out-of-order invocations make replay incomplete")
        var gapped=records;gapped.insert(.gap(.init(firstSequence:2,lastSequence:2,reason:"queue_full")),at:2)
        check(!KleptonPewTrace.replay(gapped,expectedIdentity:identity).complete,"explicit recording loss never reports parity")
        var noFooter=records;noFooter.removeLast()
        check(!KleptonPewTrace.replay(noFooter,expectedIdentity:identity).complete,"missing footer never reports parity")
        var afterFooter=records;afterFooter.append(records[1])
        check(!KleptonPewTrace.replay(afterFooter,expectedIdentity:identity).complete,"records after final footer refused")
        var badFooter=records;badFooter[badFooter.count-1] = .footer(.init(lastSequence:sequence,operationCount:sequence,droppedOperations:1,complete:true,reason:"dishonest_complete"))
        check(!KleptonPewTrace.replay(badFooter,expectedIdentity:identity).complete,"dropped count overrides complete claim")
        var duplicateHeader=records;duplicateHeader.insert(records[0],at:3)
        check(!KleptonPewTrace.replay(duplicateHeader,expectedIdentity:identity).complete,"later header never resets state to hide divergence")
        for suffix in [".pew.partial",".pew.incomplete.jsonl"] {
            let p=directory.appendingPathComponent("synthetic"+suffix);try data.write(to:p)
            check(!KleptonPewTrace.replayFile(p,expectedIdentity:identity).complete,"unfinalized filename overrides written complete footer")
        }
        var envelope=try JSONSerialization.jsonObject(with:JSONEncoder().encode(records[1])) as! [String:Any]
        var payload=Data(base64Encoded:envelope["value"] as! String)!;payload[payload.startIndex] ^= 1
        envelope["value"]=payload.base64EncodedString()
        do {let corrupt=try JSONSerialization.data(withJSONObject:envelope);_=try JSONDecoder().decode(KleptonPewTrace.Record.self,from:corrupt);check(false,"corrupt checksum accepted")}
        catch {check(true,"payload corruption detected before replay")}
        do {_=try KleptonPewTrace.decodeJSONLines(data.dropLast());check(false,"truncated final record accepted")}
        catch {check(true,"truncated line framing refused")}
        do {_=try JSONDecoder().decode(KleptonPewPew.TraceWord64.self,from:Data("\"0.03\"".utf8));check(false,"decimal double accepted as exact bits")}
        catch {check(true,"bit word shape strictly validated")}
        var invalidState=initial[0];invalidState.version=KleptonPewPew.traceStateVersion+1
        do {_=try KleptonPewPew(replaying:invalidState);check(false,"unknown state version accepted")}
        catch {check(true,"state version admission enforced")}
        let summary:[String:Any]=["checks":checks,"failures":failures,"operations":Int(sequence),"pressed_outputs":pressed,
            "collapsed_clock_output_mismatches":collapsedResult.outputMismatches,"collapsed_clock_state_mismatches":collapsedResult.stateMismatches,
            "record_bytes":data.count,"fixture":file.path,"source_identity":identity.sourceSHA256,"settings_identity":identity.settingsSHA256,"build":identity.build,
            "physical_capture":false,"transport_or_game_consumption_proven":false]
        try JSONSerialization.data(withJSONObject:summary,options:[.prettyPrinted,.sortedKeys]).write(to:directory.appendingPathComponent("test-summary.json"))
        print("\(checks) exact Pew trace checks; \(failures) failures; \(sequence) original production operations; collapsed-clock negative control has \(collapsedResult.outputMismatches) output mismatches. Recognizer boundary only.")
        if failures>0 {exit(1)}
    }
}
