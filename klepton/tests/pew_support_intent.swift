// Valve reference anatomy from ValveSoftware/steamvr_unity_plugin (BSD-3-Clause),
// through the repository's generated klvr_hand_ref.inc. The witness includes
// finite support PIP estimates marked inferred; the angular fallback is thereby
// unavailable. These are controlled host trajectories, not Nico's recordings.
import Foundation
import simd
struct SupportIntentAnatomy {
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

@main enum SupportIntentTests {
    static var checks=0,improved=0,unchanged=0,replayOperations=0
    static func check(_ ok:Bool,_ why:String){checks+=1;if !ok{fatalError(why)}}
    static func convert(_ o:BaselinePewPew.Output)->KleptonPewPew.Output {
        .init(pressed:o.pressed,closing:o.closing,posture:o.posture,reason:o.reason,
            gate:KleptonPewPew.Gate(rawValue:o.gate.rawValue)!,indexBand:o.indexBand)
    }
    static func sample(_ a:SupportIntentAnatomy,_ hand:Int,_ index:Float,_ support:Float,
                       scale:Float=1,rotation:Float=0,inferred:Bool=true)->KleptonHandSample {
        let points=a.points(hand,index:index,supportMCP:support,supportIP:support)
        let q=simd_quatf(angle:rotation,axis:simd_normalize(SIMD3<Float>(1,2,3)))
        var raw=[Float](repeating:0,count:182)
        for slot in 1..<26 {let p=q.act(points[slot]*scale)+SIMD3<Float>(0.2,0.4,-0.3);raw.replaceSubrange(slot*7..<(slot*7+7),with:[p.x,p.y,p.z,0,0,0,1])}
        let tracked=KleptonHandJoints.mask & (inferred ? ~UInt32((1<<13)|(1<<18)|(1<<23)):UInt32.max)
        return .init(joints:.init(poses:raw,valid:KleptonHandJoints.mask,tracked:tracked))
    }
    static func measuredScale(_ sample:KleptonHandSample,_ hand:Int)->Float {
        var stream=KleptonHandGestureStream();_=stream.update(sample,hand:hand,observedAt:1,now:1,poseTracked:true);return stream.handScale
    }
    static func curls(_ s:KleptonHandSample,_ scale:Float)->[Float] {
        s.fingers[1...3].map{max(0,min(1,(0.07-simd_distance(($0.base!+$0.knuckle!)/2,$0.tip!)/scale)/0.045))}
    }
    struct Pair {
        var old=BaselinePewPew(),new=KleptonPewPew(),time=1.0
        let hand:Int,scale:Float,dt:Double
        let identity=KleptonPewTrace.Identity(sourceSHA256:String(repeating:"a",count:64),settingsSHA256:String(repeating:"b",count:64),build:"support_intent_synthetic_fixture")
        var records=[KleptonPewTrace.Record](),sequence:UInt64=0
        init(hand:Int,scale:Float,hz:Int){self.hand=hand;self.scale=scale;dt=1/Double(hz);records=[.header(.init(identity:identity,initialStates:[KleptonPewPew().traceState(),KleptonPewPew().traceState()]))]}
        mutating func step(_ s:KleptonHandSample,context:UInt64=1)->(BaselinePewPew.Output,KleptonPewPew.Output) {
            time+=dt
            let a=old.update(s,side:hand,scale:scale,observedAt:time,now:time,context:context)
            let b=new.update(s,side:hand,scale:scale,observedAt:time,now:time,context:context)
            sequence+=1;records.append(.operation(.update(sequence:sequence,hand:hand,sample:s,side:hand,scale:scale,observedAt:time,now:time,context:context,output:b,after:new.traceState())))
            return(a,b)
        }
        mutating func reset() {
            old.reset(at:time);new.reset(at:time);sequence+=1
            records.append(.operation(.reset(sequence:sequence,hand:hand,time:time,reason:"synthetic_external_cancellation",after:new.traceState())))
        }
        mutating func replay()throws {
            let footer=KleptonPewTrace.Footer(lastSequence:sequence,operationCount:sequence,droppedOperations:0,complete:true,reason:"synthetic_complete")
            let encoded=try (records+[.footer(footer)]).map{try JSONEncoder().encode($0)}
            let decoded=try encoded.map{try JSONDecoder().decode(KleptonPewTrace.Record.self,from:$0)}
            let result=KleptonPewTrace.replay(decoded,expectedIdentity:identity)
            check(result.parity,"schema2 exact replay with retained support: \(result)")
            check(KleptonPewTrace.wireSchema==2 && new.traceState().version==KleptonPewPew.traceStateVersion,"observation wire stays v2; recognizer state follows its explicit version")
            replayOperations+=Int(sequence)
        }
    }
    struct CostFrame {let sample:KleptonHandSample,side:Int,scale:Float}
    @inline(never) static func oldCost(_ frames:[CostFrame],repeats:Int)->(Double,UInt64,Int) {
        var model=BaselinePewPew(),checksum:UInt64=0,pressed=0,step=0
        let start=DispatchTime.now().uptimeNanoseconds
        for _ in 0..<repeats {for frame in frames {
            step+=1;let time=1+Double(step)/90
            let out=model.update(frame.sample,side:frame.side,scale:frame.scale,observedAt:time,now:time,context:1)
            checksum &+= UInt64(out.gate.rawValue*32+out.indexBand*4+(out.pressed ? 2:0)+(out.posture ? 1:0));pressed+=out.pressed ? 1:0
        }}
        return(Double(DispatchTime.now().uptimeNanoseconds-start)/Double(step),checksum,pressed)
    }
    @inline(never) static func newCost(_ frames:[CostFrame],repeats:Int)->(Double,UInt64,Int) {
        var model=KleptonPewPew(),checksum:UInt64=0,pressed=0,step=0
        let start=DispatchTime.now().uptimeNanoseconds
        for _ in 0..<repeats {for frame in frames {
            step+=1;let time=1+Double(step)/90
            let out=model.update(frame.sample,side:frame.side,scale:frame.scale,observedAt:time,now:time,context:1)
            checksum &+= UInt64(out.gate.rawValue*32+out.indexBand*4+(out.pressed ? 2:0)+(out.posture ? 1:0));pressed+=out.pressed ? 1:0
        }}
        return(Double(DispatchTime.now().uptimeNanoseconds-start)/Double(step),checksum,pressed)
    }
    static func benchmark(_ a:SupportIntentAnatomy,_ path:String)throws {
        var result=[[String:Any]]()
        func distribution(_ samples:[Double])->[String:Any] {
            let sorted=samples.sorted()
            return ["ns_per_update_samples":samples,"min":sorted.first!,"median":sorted[sorted.count/2],"p95":sorted[Int(Double(sorted.count-1)*0.95)],"max":sorted.last!]
        }
        for relaxed in [false,true] {
            var frames=[CostFrame]()
            for side in 0...1 {for i in 0..<80 {
                let support:Float=relaxed ? (i<12 ? 0.68:0.65):0.8
                let sample=sample(a,side,i<40 || i>=72 ? 0:0.5,support)
                frames.append(.init(sample:sample,side:side,scale:measuredScale(sample,side)))
            }}
            for _ in 0..<2 {_=oldCost(frames,repeats:20);_=newCost(frames,repeats:20)}
            var old=[Double](),new=[Double](),oldSignature:UInt64=0,newSignature:UInt64=0,oldPresses=0,newPresses=0
            for n in 0..<20 {
                let before:(Double,UInt64,Int),after:(Double,UInt64,Int)
                if n%2==0 {before=oldCost(frames,repeats:100);after=newCost(frames,repeats:100)}
                else {after=newCost(frames,repeats:100);before=oldCost(frames,repeats:100)}
                old.append(before.0);new.append(after.0)
                if n>0 {check(before.1==oldSignature && after.1==newSignature,"benchmark output checksum deterministic")}
                oldSignature=before.1;newSignature=after.1;oldPresses=before.2;newPresses=after.2
            }
            if !relaxed {check(oldSignature==newSignature && oldPresses==newPresses,"constant-support cost compares identical outputs")}
            else {check(oldPresses==0 && newPresses>0,"retention workload includes the intended newly processed pulls")}
            result.append(["workload":relaxed ? "retention_witness_inferred_support_pip":"constant_support_identical_outputs",
                "updates_per_sample":frames.count*100,"samples_per_version":20,"warmup_updates_per_version":frames.count*40,
                "before":distribution(old),"candidate":distribution(new),"before_checksum":String(oldSignature),"candidate_checksum":String(newSignature),"before_pressed_outputs":oldPresses,"candidate_pressed_outputs":newPresses])
        }
        try JSONSerialization.data(withJSONObject:["scope":"Optimized host recognizer only; precomputed synthetic Valve-reference frames. Excludes ARKit, renderer, native input, game load and headset. No latency or speedup claim on device.","alternating_order":true,"workloads":result],options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:path))
        print("Optimized host recognizer cost saved; two workloads,20 alternating samples/version/workload,16000 updates/sample,checksums observed. No headset speedup claim.")
    }
    static func main()throws {
        let a=try SupportIntentAnatomy(CommandLine.arguments[1])
        if CommandLine.arguments.count>3 && CommandLine.arguments[3]=="--benchmark" {try benchmark(a,CommandLine.arguments[2]);return}
        var witnesses=[[String:Any]]()
        for hand in 0...1 {for physicalScale:Float in [0.75,1,1.25] {for rotation:Float in [0,0.7,2.4] {for hz in [60,90,120] {
            func p(_ index:Float,_ support:Float)->KleptonHandSample{sample(a,hand,index,support,scale:physicalScale,rotation:rotation)}
            let strong=p(0,0.68),hold=p(0,0.65),pull=p(0.5,0.65),scale=measuredScale(strong,hand)
            let acquired=curls(strong,scale),retained=curls(hold,scale)
            check(acquired.filter{$0>=0.45}.count>=2,"reference acquisition uses original threshold")
            check(retained.filter{$0>=0.45}.count<2 && retained.filter{$0>=0.35}.count>=2,"reference relaxation lies strictly in retention-only band")
            for i in 1...3 {check(!klPewSupportQualifiesForTesting(hold,side:hand,scale:scale,finger:i),"inferred PIP prevents angular fallback masking distance witness")}
            var pair=Pair(hand:hand,scale:scale,hz:hz)
            for _ in 0..<12 {let (old,new)=pair.step(strong);check(KleptonPewPew.TraceOutput(convert(old))==KleptonPewPew.TraceOutput(new),"initial acquisition is unchanged")}
            check(pair.old.traceState().armed && pair.new.traceState().armed,"both acquire original posture")
            for n in 0..<12 {
                let support=Float(0.68)-Float(n+1)/12*0.03
                let (_,new)=pair.step(p(0,support));check(!new.pressed,"support movement alone never fires")
            }
            check(!pair.old.traceState().armed && pair.new.traceState().armed,"old distance-only sequence disarms; new intent retains armed state")
            for _ in 0..<8 {let (_,new)=pair.step(hold);check(!new.pressed && pair.new.traceState().armed,"retained stationary neutral stays non-firing")}
            var oldPressed=0,newPressed=0
            for _ in 0..<12 {let (old,new)=pair.step(pull);oldPressed+=old.pressed ? 1:0;newPressed+=new.pressed ? 1:0}
            check(oldPressed==0 && newPressed>0,"subsequent deliberate pull succeeds only with retained intent")
            improved+=1
            let maximumTipMotion=zip(strong.fingers[1...3],hold.fingers[1...3]).map{simd_distance($0.tip!,$1.tip!)/scale}.max()!
            check(maximumTipMotion<0.01,"reference relaxation is bounded sub-centimeter fingertip motion")
            if physicalScale==1 && rotation==0 && hz==90 {witnesses.append(["hand":hand,"acquisition_curls":acquired,"retention_curls":retained,"normalized_max_tip_motion_m":maximumTipMotion,"old_pressed_frames":oldPressed,"new_pressed_frames":newPressed,"inferred_support_pip_slots":[13,18,23]])}
            // Fresh startup and post-reset acquisition never use retention.
            var cold=Pair(hand:hand,scale:scale,hz:hz)
            for _ in 0..<12 {let (old,new)=cold.step(hold);check(!old.pressed && !new.pressed && !cold.new.traceState().armed,"retention-only support cannot establish startup neutral")}
            for _ in 0..<12 {check(!cold.step(pull).1.pressed,"closed startup remains refused")}
            let opened=pair.step(p(0.5,0)).1
            check(!opened.pressed && !pair.new.traceState().armed && opened.gate == .support,"clearly open support revokes intent")
            for _ in 0..<10 {check(!pair.step(p(0.5,0.68)).1.pressed,"closed recovery cannot rearm or refire")}
            for _ in 0..<10 {check(!pair.step(hold).1.pressed && !pair.new.traceState().armed,"neutral with insufficient startup support cannot reacquire")}
            for _ in 0..<12 {_=pair.step(strong)}
            check(pair.new.traceState().armed,"original support restores neutral acquisition")
            try pair.replay();try cold.replay()
        }}}}
        // Compare the entire original acquisition/index response grid with
        // constant support (no relaxation history), not revised expectations.
        for hand in 0...1 {for support:Float in [0.60,0.65,0.68,0.8,1] {for index:Float in [0,0.10,0.20,0.30,0.35,0.40,0.45,0.50,0.60,0.75] {
            let neutral=sample(a,hand,0,support),scale=measuredScale(neutral,hand)
            var pair=Pair(hand:hand,scale:scale,hz:90)
            for frame in 0..<30 {
                let (old,new)=pair.step(sample(a,hand,frame<12 ? 0:index,support))
                check(KleptonPewPew.TraceOutput(convert(old))==KleptonPewPew.TraceOutput(new),"constant-support initial acquisition, index threshold, release and dwell match exact81")
                unchanged+=1
            }
        }}}
        for hand in 0...1 {
            func p(_ index:Float,_ support:Float)->KleptonHandSample{sample(a,hand,index,support)}
            let strong=p(0,0.68),hold=p(0,0.65),pull=p(0.5,0.65),scale=measuredScale(strong,hand)
            for issue in 0..<7 {
                var pair=Pair(hand:hand,scale:scale,hz:90)
                for _ in 0..<12 {_=pair.step(strong)}
                for _ in 0..<6 {_=pair.step(hold)}
                var bad=pull
                if issue==0 {bad.thumb=bad.fingers[0].tip}
                if issue==1 {bad.thumb=bad.fingers[1].tip}
                if issue==2 {bad.thumb=bad.fingers[2].tip}
                if issue==3 {bad.tracked=false}
                if issue==4 {bad.fingers[1].tip=nil;bad.fingers[2].tip=nil}
                if issue==5 {bad.indexMiddle=nil}
                let rejected=pair.step(bad,context:issue==6 ? 2:1).1
                check(!rejected.pressed && !pair.new.traceState().armed,"thumb/contact/tracking/missing/context interruption still revokes retained intent")
                for _ in 0..<10 {check(!pair.step(pull,context:issue==6 ? 2:1).1.pressed,"closed interrupted recovery never refires")}
                try pair.replay()
            }
            for action in 0..<8 {
                var pair=Pair(hand:hand,scale:scale,hz:90)
                for _ in 0..<12 {_=pair.step(strong)}
                for _ in 0..<8 {_=pair.step(hold)}
                var pressed=KleptonPewPew.Output()
                for _ in 0..<8 {pressed=pair.step(pull).1}
                check(pressed.pressed,"retained support gives real recognizer press before policy exclusion")
                var control=KleptonGestureOutput()
                switch action {case 0:control.menu=true;case 1:control.primary=true;case 2:control.secondary=true;case 3:control.trigger=1;case 4:control.stickTouched=true;default:break}
                let delivery=KleptonFireDeliveryPolicy.evaluate(fire:pressed,controls:control,enabled:true,poseReady:action != 7,blocked:action==6,reserved:action==5,interrupted:false)
                check(!delivery.opticalFire && delivery.invalidateHistory,"menu/eject/slide/use/stick/teleport/room/pose retains authoritative cancellation")
                pair.reset()
                for _ in 0..<10 {check(!pair.step(pull).1.pressed && !pair.new.traceState().armed,"policy reset removes retention privilege until neutral and original support return")}
                try pair.replay()
            }
            // A full/reduced index-method switch that invents no physical
            // endpoint movement must still revoke armed. Search the existing
            // independent Valve pose trajectory for that known score mismatch.
            var found=false
            for fraction in 1..<100 where !found {
                let complete=p(Float(fraction)/100,0.65)
                var reduced=complete;reduced.indexDistal=nil;reduced.trackedJointMask! &= ~(1<<9)
                var full=Pair(hand:hand,scale:scale,hz:90),partial=Pair(hand:hand,scale:scale,hz:90)
                for _ in 0..<12 {_=full.step(strong);_=partial.step(strong)}
                var f=KleptonPewPew.Output(),r=KleptonPewPew.Output()
                for _ in 0..<8 {f=full.step(complete).1;r=partial.step(reduced).1}
                if f.pressed && !r.pressed && partial.new.traceState().armed {
                    found=true
                    check(!partial.step(complete).1.pressed && !partial.new.traceState().armed,"stationary method restoration disarms while support is retention-only")
                    for _ in 0..<12 {check(!partial.step(hold).1.pressed && !partial.new.traceState().armed,"method-switch reset cannot reacquire under relaxed support")}
                    for _ in 0..<12 {_=partial.step(strong)}
                    check(partial.new.traceState().armed,"method-switch recovery requires original support and neutral")
                    try partial.replay()
                    witnesses.append(["method_switch_hand":hand,"valve_index_fraction":Float(fraction)/100,"reacquisition_required_original_support":true])
                }
            }
            check(found,"reference trajectory provides method-switch disarm witness in retention band")
        }
        try JSONSerialization.data(withJSONObject:["checks":checks,"improved_sequences":improved,"unchanged_constant_support_outputs":unchanged,"exact_replay_operations":replayOperations,"witnesses":witnesses,"physical_acceptance":false],options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:CommandLine.arguments[2]))
        print("\(checks) support-intent checks passed; \(improved) old-disarm/new-retain sequences; \(unchanged) unchanged constant-support outputs; \(replayOperations) exact schema2 replay operations. Controlled Valve-reference geometry with inferred support PIP; no physical accuracy claim.")
    }
}
