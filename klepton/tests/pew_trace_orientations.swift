// Exact supplemental orientation serialization tests. No runtime classifier.
// Compile with KL_PEW_SUPPORT_TESTING and the production HandJoints,
// HandGestures, PewPew and FireDeliveryPolicy sources. Argument: generated
// klvr_hand_ref.inc from ValveSoftware/steamvr_unity_plugin (BSD-3-Clause).
// Fixtures consume independent reference anatomy and actual mapper/recognizer/
// publication policy; they do not establish headset accuracy or shot success.
import Foundation
import simd
struct OrientationAnatomy {
    static let parents=[-1,0,1,2,3,4,1,6,7,8,9,1,11,12,13,14,1,16,17,18,19,1,21,22,23,24,0,0,0,0,0]
    let open:[[[Float]]],fist:[[[Float]]]
    init(_ path:String)throws {
        let source=try String(contentsOfFile:path,encoding:.utf8)
        func read(_ name:String)throws->[[[Float]]] {
            let marker="kRef\(name)[2][31][7] = {"
            guard let start=source.range(of:marker),let end=source.range(of:"};",range:start.upperBound..<source.endIndex) else{throw CocoaError(.coderInvalidValue)}
            let regex=try NSRegularExpression(pattern:#"[-+]?[0-9]*\.?[0-9]+(?:[eE][-+]?[0-9]+)?(?=f)"#)
            let rows=String(source[start.upperBound..<end.lowerBound]).components(separatedBy:"\n").compactMap{line->[Float]? in
                let m=regex.matches(in:line,range:NSRange(line.startIndex...,in:line));if m.isEmpty{return nil};precondition(m.count==7)
                return m.map{Float(String(line[Range($0.range,in:line)!]))!}
            };precondition(rows.count==62);return [Array(rows[..<31]),Array(rows[31...])]
        }
        open=try read("Open");fist=try read("Fist")
    }
    func points(_ hand:Int,index:Float,supportMCP:Float=1,supportIP:Float=1,thumbRoot:Float=0,thumbOther:Float=0,fingerScale:Float=1)->[SIMD3<Float>] {
        var p=[SIMD3<Float>](repeating:.zero,count:31),q=[simd_quatf](repeating:simd_quatf(angle:0,axis:SIMD3(1,0,0)),count:31)
        for i in 0..<31 {
            let t:Float
            if i==2 {t=thumbRoot}
            else if (3...5).contains(i){t=thumbOther}
            else if (6...10).contains(i){t=index}
            else if [12,17,22].contains(i){t=supportMCP}
            else if [13,14,15,18,19,20,23,24,25].contains(i){t=supportIP}
            else if [11,16,21].contains(i){t=1}
            else {t=0}
            let a=open[hand][i],b=fist[hand][i]
            var local=SIMD3(a[0],a[1],a[2])*(1-t)+SIMD3(b[0],b[1],b[2])*t
            if [8,9,10,13,14,15,18,19,20,23,24,25].contains(i){local*=fingerScale}
            let rot=simd_slerp(simd_quatf(vector:SIMD4(a[3],a[4],a[5],a[6])),simd_quatf(vector:SIMD4(b[3],b[4],b[5],b[6])),t)
            let parent=Self.parents[i]
            if parent<0 {p[i]=local;q[i]=rot}else{p[i]=p[parent]+q[parent].act(local);q[i]=q[parent]*rot}
        }
        return p
    }
    func sample(_ hand:Int,index:Float,supportMCP:Float=1,supportIP:Float=1,thumbRoot:Float=0,thumbOther:Float=0,fingerScale:Float=1,rotation:Float=0)->KleptonHandSample {
        let p=points(hand,index:index,supportMCP:supportMCP,supportIP:supportIP,thumbRoot:thumbRoot,thumbOther:thumbOther,fingerScale:fingerScale)
        let rot=simd_quatf(angle:rotation,axis:simd_normalize(SIMD3<Float>(1,2,3)))
        var raw=[Float](repeating:0,count:182)
        for i in 1..<26 {let v=rot.act(p[i])+SIMD3<Float>(0.2,0.4,-0.3);raw.replaceSubrange(i*7..<(i*7+7),with:[v.x,v.y,v.z,0,0,0,1])}
        return KleptonHandSample(joints:.init(poses:raw,valid:KleptonHandJoints.mask,tracked:KleptonHandJoints.mask))
    }
}

@main enum PewTraceOrientationTests {
    typealias Trace=KleptonPewTrace
    typealias Rotations=Trace.JointRotations
    static var checks=0
    static func check(_ value:Bool,_ why:String){checks+=1;if !value{fatalError(why)}}
    static func object(_ value:some Encodable)throws->[String:Any] {
        try JSONSerialization.jsonObject(with:JSONEncoder().encode(value)) as! [String:Any]
    }
    static func data(_ value:Any)throws->Data {try JSONSerialization.data(withJSONObject:value,options:[.sortedKeys])}
    static func refused(_ value:[String:Any],_ why:String) {
        do {_=try JSONDecoder().decode(Trace.Sample.self,from:data(value));check(false,why)} catch {checks+=1}
    }
    static func frame(_ points:[SIMD3<Float>],variant:Int=0,valid:UInt32=KleptonHandJoints.mask,
                      tracked:UInt32=KleptonHandJoints.mask)->KleptonHandJoints {
        var raw=[Float](repeating:0,count:182)
        for i in 1..<26 {
            let p=points[i]+SIMD3<Float>(0.2,0.4,-0.3)
            var q:SIMD4<Float>
            if variant<2 {q=SIMD4(Float(bitPattern:variant==0 ? 0x80000000:0),0,0,variant==0 ? 1:-1)}
            else {q=simd_quatf(angle:Float(i+variant)*0.13,axis:simd_normalize(SIMD3<Float>(1,2,3))).vector}
            if variant==3 {q = -q}
            raw.replaceSubrange(i*7..<(i*7+7),with:[p.x,p.y,p.z,q.x,q.y,q.z,q.w])
        }
        return .init(poses:raw,valid:valid,tracked:tracked)
    }
    static func typedAndBits(_ anatomy:OrientationAnatomy)throws {
        for hand in 0...1 {for variant in 0..<6 {for inferred in [false,true] {
            let mask=KleptonHandJoints.mask & (inferred ? ~UInt32((1<<8)|(1<<22)):UInt32.max)
            let source=frame(anatomy.points(hand,index:0.32),variant:variant,tracked:mask)
            let sample=KleptonHandSample(joints:source),rotations=Rotations(joints:source,sample:sample)!
            check(rotations.valid==Rotations.selectedMask && rotations.tracked==mask & Rotations.selectedMask,"selected valid/tracked masks exact")
            check(rotations.joints.map(\.joint)==Rotations.selectedSlots,"eight ascending exact selected slots")
            for row in rotations.joints {
                let offset=row.joint*7
                check([row.x.bits,row.y.bits,row.z.bits,row.w.bits] == (3...6).map{source.poses[offset+$0].bitPattern},"q bits copied without second normalization or sign canonicalization")
            }
            if variant==0 {check(rotations.joints[0].x.bits==0x80000000,"signed zero q component retained")}
            if variant==1 {check(rotations.joints[0].w.floatValue == -1,"negative identity representative retained")}
            let box=Trace.Sample(sample,jointRotations:rotations)
            let decoded=try JSONDecoder().decode(Trace.Sample.self,from:JSONEncoder().encode(box))
            check(decoded==box && decoded.jointRotations==rotations,"exact quaternion metadata roundtrip")
            check(try Trace.Sample(decoded.value()) == Trace.Sample(sample),"rotation metadata never changes core sample values")
        }}}
        let source=frame(anatomy.points(1,index:0)),sample=KleptonHandSample(joints:source)
        var changed=sample;changed.wrist!.x=changed.wrist!.x.nextUp
        check(Rotations(joints:source,sample:changed)==nil,"one point-bit mismatch refuses producer context")
        let good=Rotations(joints:source,sample:sample)!
        check(!good.matches(changed) && !Trace.Sample(changed,jointRotations:good).hasValidSupplementalContext,"live metadata cannot be reused with a different consumed sample")
        changed=sample;changed.trackedJointMask! ^= 1<<2
        check(Rotations(joints:source,sample:changed)==nil,"factory matches full supplied confidence mask")
        changed=sample;changed.tracked=false
        check(Rotations(joints:source,sample:changed)==nil,"cleared observation has no rotations")
        changed=sample;changed.trackedJointMask=nil
        check(Rotations(joints:source,sample:changed)==nil,"missing mask is unavailable, not observed")
        changed=sample;changed.fingers.removeLast()
        check(Rotations(joints:source,sample:changed)==nil,"non-null context requires four fingers")
        changed=sample;changed.fingers[0].middle=nil
        check(Rotations(joints:source,sample:changed)==nil,"canonical/duplicate index alias nil presence must match")
        let partial=frame(anatomy.points(1,index:0),valid:KleptonHandJoints.mask & ~(1<<9))
        let partialSample=KleptonHandSample(joints:partial)
        let absent=Rotations(joints:partial,sample:partialSample)!
        check(absent.joints.count==7 && absent.valid & (1<<9)==0,"missing valid joint records absence, not identity quaternion")
        let missingWrist=frame(anatomy.points(1,index:0),valid:KleptonHandJoints.mask & ~(1<<1))
        check(Rotations(joints:missingWrist,sample:KleptonHandSample(joints:missingWrist))==nil,"missing wrist cannot produce context")
        let nilBox=try object(Trace.Sample(KleptonHandSample()))
        check(nilBox["inputSchema"] as? String==Trace.inputSchema && nilBox["jointRotations"] is NSNull,"v3 absent observations explicitly encode null")
    }
    static func malformed(_ anatomy:OrientationAnatomy)throws {
        let source=frame(anatomy.points(1,index:0)),sample=KleptonHandSample(joints:source)
        let base=try object(Trace.Sample(sample,jointRotations:Rotations(joints:source,sample:sample)))
        let edits:[(inout [String:Any])->Void]=[
            {$0.removeValue(forKey:"jointRotations")},{$0["extra"]=1},{$0["inputSchema"]=Trace.legacyInputSchema},
            {$0["tracked"]=false},{$0.removeValue(forKey:"trackedJointMask")},{$0["trackedJointMask"]=0},
            {$0.removeValue(forKey:"wrist")},{$0["fingers"]=Array(($0["fingers"] as! [Any]).prefix(3))},
            {var f=$0["fingers"] as! [[String:Any]];f[0]["middle"]=NSNull();$0["fingers"]=f},
            {var p=$0["indexDistal"] as! [String:Any];p["x"]="7fc01234";$0["indexDistal"]=p},
        ]
        for edit in edits {var bad=base;edit(&bad);refused(bad,"invalid sample/schema/source context refused")}
        let metadataEdits:[(inout [String:Any])->Void]=[
            {$0["schema"]=2},{$0["source"]="predicted"},{$0["representation"]="local_wxyz"},{$0["extra"]=0},
            {$0["valid"]=UInt32.max},{$0["tracked"]=UInt32.max},{$0["valid"]=0},
            {var j=$0["joints"] as! [[String:Any]];j.removeLast();$0["joints"]=j},
            {var j=$0["joints"] as! [[String:Any]];j.swapAt(0,1);$0["joints"]=j},
            {var j=$0["joints"] as! [[String:Any]];j[1]=j[0];$0["joints"]=j},
            {var j=$0["joints"] as! [[String:Any]];j.append(j[0]);$0["joints"]=j},
            {var j=$0["joints"] as! [[String:Any]];j[0]["joint"]=2;$0["joints"]=j},
            {var j=$0["joints"] as! [[String:Any]];j[0]["extra"]=0;$0["joints"]=j},
            {var j=$0["joints"] as! [[String:Any]];j[0]["w"]="00000000";$0["joints"]=j},
            {var j=$0["joints"] as! [[String:Any]];j[0]["w"]="7fc01234";$0["joints"]=j},
            {var j=$0["joints"] as! [[String:Any]];j[0]["w"]="7f800000";$0["joints"]=j},
            {var j=$0["joints"] as! [[String:Any]];j[0]["w"]="3F800000";$0["joints"]=j}
        ]
        for edit in metadataEdits {var bad=base,m=bad["jointRotations"] as! [String:Any];edit(&m);bad["jointRotations"]=m;refused(bad,"invalid nested quaternion metadata refused")}
        var legacy=try object(Trace.Sample(sample));legacy["inputSchema"]=Trace.legacyInputSchema
        refused(legacy,"v2 forbids new field even when null")
        legacy.removeValue(forKey:"jointRotations")
        let old=try JSONDecoder().decode(Trace.Sample.self,from:data(legacy))
        check(old.jointRotations==nil && old.hasValidSupplementalContext,"v2 explicitly lacks rotations")
        var encoded=try object(old)
        check(encoded["jointRotations"]==nil,"legacy reencoding does not silently upgrade")
        encoded["jointRotations"]=base["jointRotations"];refused(encoded,"v2 forbids non-null rotations")
        for (norm,accept) in [(Float(1.00004),true),(Float(1.00006),false)] {
            var value=base,m=value["jointRotations"] as! [String:Any],j=m["joints"] as! [[String:Any]]
            j[0]["w"]=String(format:"%08x",norm.bitPattern);m["joints"]=j;value["jointRotations"]=m
            if accept {_=try JSONDecoder().decode(Trace.Sample.self,from:data(value));checks+=1}
            else {refused(value,"Double accumulated near-unit tolerance enforced")}
        }
    }
    static func fileData(_ rows:[Trace.Record])throws->Data {
        var data=Data();for row in rows {data.append(try JSONEncoder().encode(row));data.append(10)};return data
    }
    static func writer(_ anatomy:OrientationAnatomy,_ root:URL)throws->[Trace.Record] {
        let identity=Trace.Identity(sourceSHA256:String(repeating:"a",count:64),settingsSHA256:String(repeating:"b",count:64),build:"orientation-writer-fixture")
        let owner=UUID(),capture=KleptonPewTraceCapture(directory:root.appendingPathComponent("writer"),clock:{1000})
        var models=[KleptonPewPew(),KleptonPewPew()],without=[KleptonPewPew(),KleptonPewPew()]
        try capture.arm(identity:identity)
        check(capture.beginIfReady(owner:owner,initialStates:models.map{$0.traceState()},gameReady:true),"actual writer starts from exact current states")
        var pressed=0
        for i in 0..<48 {
            let hand=i%2,fraction:Float=(16..<32).contains(i) ? 0.32:0
            let frame=frame(anatomy.points(hand,index:fraction),variant:i%6)
            let sample=KleptonHandSample(joints:frame),time=1+Double(i)/90
            let rotations=i%3==0 ? nil:Rotations(joints:frame,sample:sample)!
            let plain=without[hand].update(sample,side:hand,scale:1,observedAt:time,now:time,context:1)
            let restored=try Trace.Sample(sample,jointRotations:rotations).value()
            let output=models[hand].update(restored,side:hand,scale:1,observedAt:time,now:time,context:1)
            check(Trace.TraceOutputForTest(plain)==Trace.TraceOutputForTest(output),"rotations absent/present/varied never affect decisions")
            check(without[hand].traceState()==models[hand].traceState(),"rotations never enter recognizer state")
            if output.pressed {pressed+=1}
            check(capture.recordUpdate(owner:owner,hand:hand,sample:sample,side:hand,scale:1,observedAt:time,now:time,context:1,
                output:output,after:models[hand].traceState(),jointRotations:rotations) != nil,"actual writer accepts exact context")
        }
        check(pressed>0,"writer parity exercises actual recognized pulls")
        check(capture.finish(waitTimeout:5),"actual v3 writer finalizes")
        let url=capture.lastSavedURL!,rows=try Trace.decodeJSONLines(Data(contentsOf:url))
        check(Trace.replay(rows,expectedIdentity:identity).parity,"actual v3 file replays exact decisions/state ignoring rotations")
        if case .header(let h)=rows[0]{check(h.inputSchema==Trace.inputSchema,"new writer declares v3")}
        let updates=rows.compactMap{row->Trace.Update? in if case .operation(let op)=row{return op.update};return nil}
        check(updates.filter{$0.sample.jointRotations==nil}.count==16 && updates.filter{$0.sample.jointRotations != nil}.count==32,"actual writer retains null versus captured observations")
        var legacy=rows
        for i in legacy.indices {
            switch legacy[i] {
            case .header(var h):h.inputSchema=Trace.legacyInputSchema;legacy[i] = .header(h)
            case .operation(var op):if var update=op.update {update.sample.inputSchema=Trace.legacyInputSchema;update.sample.jointRotations=nil;op.update=update};legacy[i] = .operation(op)
            default:break
            }
        }
        let legacyData=try fileData(legacy);try legacyData.write(to:root.appendingPathComponent("legacy-v2.pew.jsonl"))
        check(Trace.replay(try Trace.decodeJSONLines(legacyData),expectedIdentity:identity).parity,"uniform v2 preserves core replay")
        for mixed in [[rows[0]]+Array(legacy.dropFirst()),[legacy[0]]+Array(rows.dropFirst())] {
            do {_=try Trace.decodeJSONLines(fileData(mixed));check(false,"mixed schema decode refused")} catch {checks+=1}
            check(!Trace.replay(mixed,expectedIdentity:identity).parity,"typed mixed schema replay refused")
        }
        try FileManager.default.copyItem(at:url,to:root.appendingPathComponent("current-v3.pew.jsonl"))
        return rows
    }
    static func rejectedWriterContext(_ anatomy:OrientationAnatomy,_ root:URL)throws {
        let source=frame(anatomy.points(1,index:0)),original=KleptonHandSample(joints:source)
        let rotations=Rotations(joints:source,sample:original)!
        var different=original;different.wrist!.x=different.wrist!.x.nextUp
        var model=KleptonPewPew()
        let capture=KleptonPewTraceCapture(directory:root.appendingPathComponent("mismatched-context"),clock:{1000})
        let identity=Trace.Identity(sourceSHA256:String(repeating:"a",count:64),settingsSHA256:String(repeating:"b",count:64),build:"orientation-mismatch-fixture")
        let owner=UUID();try capture.arm(identity:identity)
        _=capture.beginIfReady(owner:owner,initialStates:[model.traceState(),model.traceState()],gameReady:true)
        let output=model.update(different,side:1,scale:1,observedAt:1,now:1,context:1),before=model.traceState()
        let accepted=capture.recordUpdate(owner:owner,hand:1,sample:different,side:1,scale:1,observedAt:1,now:1,context:1,
            output:output,after:before,jointRotations:rotations)
        check(accepted==nil && model.traceState()==before,"invalid supplemental source is rejected without changing controls/state")
        check(capture.finish(waitTimeout:5),"mismatched source recording finalizes honestly")
        let records=try Trace.decodeJSONLines(Data(contentsOf:capture.lastSavedURL!))
        if case .footer(let footer)=records.last! {
            check(!footer.complete && footer.operationCount==0 && footer.droppedOperations==1 && footer.reason=="invalid_record",
                  "source mismatch cannot silently become a complete null-metadata recording")
        } else {fatalError("missing mismatch footer")}
    }
    static func size(_ rows:[Trace.Record],_ anatomy:OrientationAnatomy,_ root:URL)throws {
        var entries=[[String:Any]]()
        var samples=rows
        for hand in 0...1 {
            var model=KleptonPewPew(),time=1.0
            let extensionFrames:[Float]=(1...12).map{Float(0.32)-Float($0)/12*0.16}
            let fractions=Array(repeating:Float(0.32),count:12) + extensionFrames +
                Array(repeating:Float(0.16),count:8) + Array(repeating:Float(0.32),count:12)
            for (index,fraction) in fractions.enumerated() {
                time+=1/90
                let frame=frame(anatomy.points(hand,index:fraction),variant:index%6),sample=KleptonHandSample(joints:frame)
                let output=model.update(sample,side:hand,scale:1,observedAt:time,now:time,context:1)
                samples.append(.operation(.update(sequence:20_000,hand:hand,sample:sample,side:hand,scale:1,
                    observedAt:time,now:time,context:1,output:output,after:model.traceState(),jointRotations:Rotations(joints:frame,sample:sample))))
            }
            check(model.traceState().relativeRearm.baseline != nil,"encoded-size probe includes actual active relative-rearm state")
        }
        for row in samples {
            if case .operation(let op)=row,let update=op.update,update.sample.jointRotations != nil {
                let full=try JSONEncoder().encode(row).count+1
                var empty=op;empty.update!.sample.jointRotations=nil
                let absent=try JSONEncoder().encode(Trace.Record.operation(empty)).count+1
                entries.append(["full_v3_line_bytes":full,"null_v3_line_bytes":absent,"added_bytes":full-absent])
            }
        }
        let maximum=entries.map{$0["full_v3_line_bytes"] as! Int}.max()!
        let framing=try JSONEncoder().encode(rows[0]).count+JSONEncoder().encode(rows.last!).count+2
        let result:[String:Any]=["observed_records":entries,"maximum_full_line_bytes":maximum,
            "representative_header_footer_bytes":framing,
            "two_hands_30_seconds_90Hz_bytes":maximum*2*90*30+framing,
            "two_hands_30_seconds_120Hz_bytes":maximum*2*120*30+framing,
            "fits_90Hz_bound":maximum*2*90*30+framing<32*1024*1024,
            "fits_120Hz_bound":maximum*2*120*30+framing<32*1024*1024,
            "existing_file_cap_bytes":32*1024*1024,
            "scope":"Representative exact JSON/base64 envelope size, not a frame-rate or device-performance measurement. Existing file quota remains enforced."]
        try data(result).write(to:root.appendingPathComponent("size.json"))
    }
    static func main()throws {
        let anatomy=try OrientationAnatomy(CommandLine.arguments[1]),root=URL(fileURLWithPath:CommandLine.arguments[2])
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        try typedAndBits(anatomy);try malformed(anatomy)
        let rows=try writer(anatomy,root);try rejectedWriterContext(anatomy,root);try size(rows,anatomy,root)
        if CommandLine.arguments.count>3 {
            let legacy=try Trace.decodeJSONLines(Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[3])))
            let expected=Trace.Identity(sourceSHA256:String(repeating:"a",count:64),settingsSHA256:String(repeating:"b",count:64),build:"host_real_native_persistence_fixture")
            check(Trace.replay(legacy,expectedIdentity:expected).parity,"archived actual v2/state2 synthetic trace still replays with explicit fixture identity")
        }
        print("\(checks) supplemental orientation checks passed; actual v3 writer + legacy v2/core replay. No recognition or device changes.")
    }
}

private extension KleptonPewTrace {
    typealias TraceOutputForTest=KleptonPewPew.TraceOutput
}

