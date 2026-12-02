import Foundation
import simd

struct RearmReferenceAnatomy {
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


@main enum RelativeRearmTests {
    typealias Helper=KleptonPewRearm
    static var checks=0
    static func check(_ ok:Bool,_ why:String){checks+=1;if !ok{fatalError(why)}}
    static func close(_ a:Float,_ b:Float)->Bool{abs(a-b)<0.000001}
    struct Rig {
        var helper=Helper(),time=1.0
        let dt:Double
        init(_ hz:Int=90){dt=1/Double(hz)}
        mutating func step(_ amount:Float,key:UInt32?=7,complete:Bool=true,eligible:Bool=true,methodChanged:Bool=false)->Helper.Output {
            time+=dt
            return helper.update(amount:amount,observedAt:time,now:time,complete:complete,eligible:eligible,
                measurementKey:key,methodChanged:methodChanged)
        }
        mutating func acquire() {
            for _ in 0..<4 {_=step(0.95)}
            _=step(0.80);let out=step(0.60)
            if !out.acquired {_=step(0.55)}
            check(helper.isActive,"deliberate multi-step opening establishes relative reference")
        }
    }
    static func integrated(_ path:String)throws {
        let reference=try RearmReferenceAnatomy(path)
        var cases=0,operations=0
        for side in 0...1 {for physicalScale:Float in [0.75,1,1.25] {for rotation:Float in [0,0.7,2.4] {for hz in [45,60,90,120] {
            func pose(_ fraction:Float,keyChange:Bool=false)->KleptonHandSample {
                let points=reference.points(side,index:fraction)
                let q=simd_quatf(angle:rotation,axis:simd_normalize(SIMD3<Float>(1,2,3)))
                var raw=[Float](repeating:0,count:182)
                for slot in 1..<26 {let p=q.act(points[slot]*physicalScale)+SIMD3<Float>(0.2,0.4,-0.3);raw.replaceSubrange(slot*7..<(slot*7+7),with:[p.x,p.y,p.z,0,0,0,1])}
                return .init(joints:.init(poses:raw,valid:KleptonHandJoints.mask,tracked:KleptonHandJoints.mask & (keyChange ? ~(1<<8):UInt32.max)))
            }
            var scaleStream=KleptonHandGestureStream();_=scaleStream.update(pose(0.32),hand:side,observedAt:1,now:1,poseTracked:true)
            let scale=scaleStream.handScale
            var model=KleptonPewPew(),old=BaselinePewPew(),time=1.0,sequence:UInt64=0
            let identity=KleptonPewTrace.Identity(sourceSHA256:String(repeating:"a",count:64),settingsSHA256:String(repeating:"b",count:64),build:"relative_rearm_reference_fixture")
            var records:[KleptonPewTrace.Record]=[.header(.init(identity:identity,initialStates:[KleptonPewPew().traceState(),KleptonPewPew().traceState()]))]
            func step(_ sample:KleptonHandSample)->(KleptonPewPew.Output,BaselinePewPew.Output) {
                time+=1/Double(hz)
                let before=model.traceState().relativeRearm.baseline != nil
                let output=model.update(sample,side:side,scale:scale,observedAt:time,now:time,context:1)
                let baseline=old.update(sample,side:side,scale:scale,observedAt:time,now:time,context:1)
                if !before && model.traceState().relativeRearm.baseline != nil {check(!output.pressed,"integrated relative acquisition frame never fires")}
                sequence+=1;records.append(.operation(.update(sequence:sequence,hand:side,sample:sample,side:side,scale:scale,observedAt:time,now:time,context:1,output:output,after:model.traceState())))
                return(output,baseline)
            }
            for _ in 0..<12 {
                let out=step(pose(0.32))
                check(!out.0.pressed && !out.1.pressed && !model.traceState().armed,"reference closed startup remains unarmed")
            }
            let openingSteps=Int(ceil(0.16*Double(hz)))
            for n in 1...openingSteps {
                let out=step(pose(0.32-Float(n)/Float(openingSteps)*0.16))
                check(!out.0.pressed && !out.1.pressed,"actual reference opening never fires")
            }
            let state=model.traceState()
            check(state.relativeRearm.baseline != nil && state.armed && !old.traceState().armed,"bent-neutral reference extension resolves old unarmed sequence")
            let amount=state.previousGeometry!.amount.floatValue
            check(amount>0.30 && amount<=0.70,"reference endpoint is ergonomic bent neutral, outside original absolute-neutral range")
            for _ in 0..<8 {check(!step(pose(0.16)).0.pressed,"holding bent neutral stays nonfiring")}
            var recognized=0,baselineRecognized=0
            for _ in 0..<12 {let out=step(pose(0.32));recognized+=out.0.pressed ? 1:0;baselineRecognized+=out.1.pressed ? 1:0}
            check(recognized>0 && baselineRecognized==0,"actual integrated deliberate pull works where exact81 stays unarmed")
            for _ in 0..<8 {check(!step(pose(0.16)).0.pressed,"observed relative opening releases actual recognizer")}
            // A lower corrected estimate at a new confidence key cannot lower
            // thresholds, even after many new timestamps or a closing rebound.
            let preserved=model.traceState().relativeRearm.baseline!.floatValue
            _=step(pose(0.10,keyChange:true))
            for _ in 0..<8 {check(!step(pose(0.10,keyChange:true)).0.pressed,"stationary quality correction cannot fire")}
            check(model.traceState().relativeRearm.baselineFrozen && close(model.traceState().relativeRearm.baseline!.floatValue,preserved),"integrated quality transition freezes established range")
            let target=(Float(0.65)+max(0.65,preserved+0.20))/2
            func measure(_ fraction:Float)->Float {
                var probe=KleptonPewPew();_=probe.update(pose(fraction),side:side,scale:scale,observedAt:1,now:1,context:1)
                return probe.traceState().previousGeometry!.amount.floatValue
            }
            var lower:Float=0,upper:Float=0.4
            for _ in 0..<18 {let midpoint=(lower+upper)/2;if measure(midpoint)<target {lower=midpoint}else{upper=midpoint}}
            let rebound=pose((lower+upper)/2,keyChange:true)
            for _ in 0..<12 {check(!step(rebound).0.pressed,"corrected key plus rebound below original range cannot become a shot")}
            // The helper stays frozen; only the parent's original neutral dwell
            // can hand back to the original absolute range.
            _=step(pose(0,keyChange:true))
            check(model.traceState().relativeRearm.baseline != nil,"absolute handback does not bypass original neutral dwell")
            for _ in 0..<8 {_=step(pose(0,keyChange:true))}
            check(model.traceState().relativeRearm.baseline==nil && model.traceState().armed,"original neutral dwell completes handback")
            var conventional=0
            for _ in 0..<8 {let out=step(pose(0.32,keyChange:true));conventional+=out.0.pressed ? 1:0;check(out.0.pressed==out.1.pressed,"normal absolute path remains exact after handback")}
            check(conventional>0,"normal absolute pull remains usable")
            records.append(.footer(.init(lastSequence:sequence,operationCount:sequence,droppedOperations:0,complete:true,reason:"fixture_complete")))
            let decoded=try records.map{try JSONDecoder().decode(KleptonPewTrace.Record.self,from:JSONEncoder().encode($0))}
            let replay=KleptonPewTrace.replay(decoded,expectedIdentity:identity)
            check(replay.parity,"actual recognizer/helper/state-version2 exact replay: \(replay)")
            operations+=Int(sequence);cases+=1
        }}}}
        var interruptionCases=0
        for side in 0...1 {
            func p(_ fraction:Float)->KleptonHandSample{reference.sample(side,index:fraction)}
            var stream=KleptonHandGestureStream();_=stream.update(p(0.32),hand:side,observedAt:1,now:1,poseTracked:true)
            let scale=stream.handScale
            func ready()->(KleptonPewPew,Double) {
                var m=KleptonPewPew(),time=1.0
                for _ in 0..<12 {time+=1/90;_=m.update(p(0.32),side:side,scale:scale,observedAt:time,now:time,context:1)}
                for i in 1...12 {time+=1/90;_=m.update(p(0.32-Float(i)/12*0.16),side:side,scale:scale,observedAt:time,now:time,context:1)}
                check(m.traceState().relativeRearm.baseline != nil && m.traceState().armed,"relative mode established before integration interruption")
                return(m,time)
            }
            for fault in 0..<10 {
                var (model,time)=ready();var sample=p(0.32);time+=1/90
                var observed=time,now=time,context:UInt64=1,hand=side
                switch fault {
                case 0:sample.tracked=false
                case 1:sample.thumb=sample.fingers[0].tip
                case 2:sample.fingers[1].tip=nil;sample.fingers[2].tip=nil
                case 3:sample.indexMiddle=nil
                case 4:sample.indexDistal=nil
                case 5:context=2
                case 6:hand=1-side
                case 7:observed=time-0.11
                case 8:now=time-0.02;observed=now
                default:model.reset(at:time)
                }
                let rejected=model.update(sample,side:hand,scale:scale,observedAt:observed,now:now,context:context)
                check(!rejected.pressed && !model.traceState().armed && model.traceState().relativeRearm.baseline==nil,"actual posture/tracking/method/context/clock/reset retires relative parent admission")
                for _ in 0..<12 {time+=1/90;let out=model.update(p(0.32),side:side,scale:scale,observedAt:time,now:time,context:context);check(!out.pressed && !model.traceState().armed,"actual closed recovery cannot inherit relative admission")}
                interruptionCases+=1
            }
            for control in 0..<5 {
                var (model,time)=ready();var fire=KleptonPewPew.Output()
                for _ in 0..<12 {time+=1/90;fire=model.update(p(0.32),side:side,scale:scale,observedAt:time,now:time,context:1)}
                check(fire.pressed,"actual relative press exists before policy cancellation")
                var input=KleptonGestureOutput()
                if control==0 {input.menu=true};if control==1 {input.primary=true};if control==2 {input.secondary=true};if control==3 {input.trigger=1}
                let policy=KleptonFireDeliveryPolicy.evaluate(fire:fire,controls:input,enabled:true,poseReady:true,blocked:false,reserved:control==4,interrupted:false)
                check(!policy.opticalFire && policy.invalidateHistory,"actual menu/eject/slide/use/teleport policy still wins")
                model.reset(at:time)
                for _ in 0..<12 {time+=1/90;let out=model.update(p(0.32),side:side,scale:scale,observedAt:time,now:time,context:1);check(!out.pressed && model.traceState().relativeRearm.baseline==nil,"policy reset does not refire while closed")}
                interruptionCases+=1
            }
        }
        print("\(interruptionCases) actual relative-mode interruption/policy histories retain cancellation and closed-recovery refusal.")
        print("\(cases) integrated Valve-reference trajectories across hands/scales/rotations/cadences; \(operations) exact wire2/state2 replay operations. Old81 remained unarmed on the bent-neutral sequence; no physical accuracy claim.")
    }
    static func main()throws {
        var acquiredCases=0
        for hz in [45,60,90,120] {
            var r=Rig(hz),acquired=0
            for _ in 0..<20 {check(!r.step(0.95).acquired && !r.helper.isActive,"held closed startup cannot arm")}
            let steps=Int(ceil(0.16*Double(hz)))
            for i in 1...steps {
                let amount=Float(0.95)-Float(i)/Float(steps)*0.40
                let out=r.step(amount)
                if out.acquired {
                    acquired+=1
                    check(amount>0.30 && amount<=0.70 && amount<out.pressThreshold,"relative acquisition cannot itself meet press threshold")
                    check(out.releaseThreshold<out.pressThreshold,"retained press/release thresholds stay ordered")
                }
            }
            check(acquired==1 && r.helper.isActive,"one deliberate bent-neutral opening arms once at each cadence")
            check(close(r.helper.state.baseline!.floatValue,0.55),"reference follows further observed opening")
            let held=r.step(0.57)
            check(close(held.baseline!,0.55) && close(held.pressThreshold,0.75) && close(held.releaseThreshold,0.60),"ergonomic reference adapts only toward opening")
            for _ in 0..<12 {let pull=r.step(0.95);check(!pull.acquired && close(pull.baseline!,0.55),"pull cannot raise baseline or manufacture another acquisition")}
            let open=r.step(0.20)
            check(close(open.pressThreshold,0.65) && close(open.releaseThreshold,0.40),"continued complete opening converges to existing absolute thresholds")
            acquiredCases+=1
        }
        // Bounds remain engineering choices, not a personal calibration or a
        // classifier able to distinguish every multi-frame tracking correction.
        for endpoint:Float in [0.30,0.25,0.10] {
            var r=Rig(45);_=r.step(0.60);_=r.step(0.44)
            check(!r.step(endpoint).acquired && !r.helper.isActive,"absolute-neutral range retains original acquisition path")
        }
        var boundary=Rig(45);_=boundary.step(0.95);_=boundary.step(0.80)
        check(boundary.step(0.70).acquired,"upper reference endpoint inclusive")
        check(close(boundary.step(0.90).pressThreshold,0.90),"maximum retained reference still leaves observable pull room")
        boundary=Rig(45);_=boundary.step(0.95);_=boundary.step(0.80)
        check(!boundary.step(Float(0.70).nextUp).acquired,"endpoint above cap cannot acquire")
        // A large first extension remains one step. Static/ULP/noise repeats
        // cannot supply the additional meaningful observed motion.
        for hz in [45,60,90,120] {
            var r=Rig(hz);_=r.step(0.95);check(!r.step(0.60).acquired,"single snap does not arm")
            for i in 0..<80 {
                let amount:Float=i%2==0 ? 0.60:Float(0.60).nextDown
                check(!r.step(amount).acquired && !r.helper.isActive,"snap plus ULP/static samples cannot arm")
            }
            var fast=Rig(hz);_=fast.step(0.95);_=fast.step(0.60)
            var out=fast.step(0.57)
            if hz>=120 {check(!out.acquired,"two fast steps still require observed duration");out=fast.step(0.54)}
            check(out.acquired,"large first step plus meaningful continued opening remains usable")
        }
        var timer=Helper()
        _=timer.update(amount:0.95,observedAt:1,now:1,complete:true,eligible:true,measurementKey:7)
        _=timer.update(amount:0.80,observedAt:1.005,now:1.005,complete:true,eligible:true,measurementKey:7)
        check(!timer.update(amount:0.60,observedAt:1.010,now:1.010,complete:true,eligible:true,measurementKey:7).acquired,"too-short observed motion cannot arm")
        for t in [1.02,1.03,1.04] {check(!timer.update(amount:0.60,observedAt:t,now:t,complete:true,eligible:true,measurementKey:7).acquired,"elapsed time alone never arms")}
        check(timer.update(amount:0.55,observedAt:1.05,now:1.05,complete:true,eligible:true,measurementKey:7).acquired,"fresh additional opening can complete causal evidence")
        for hz in [45,60,90,120] {
            var jitter=Rig(hz)
            for i in 0..<1000 {check(!jitter.step(0.85+0.015*sin(Float(i)*0.7)).acquired,"bounded closed-pose jitter cannot arm")}
            var slow=Rig(hz)
            for i in 0...hz {check(!slow.step(0.95-Float(i)/Float(hz)*0.30).acquired,"opening outside350ms window cannot accumulate indefinitely")}
        }
        var dup=Helper()
        _=dup.update(amount:0.95,observedAt:1,now:1,complete:true,eligible:true,measurementKey:7)
        for i in 1...6 {
            check(!dup.update(amount:0.60-Float(i)*0.03,observedAt:1,now:1+Double(i)*0.01,complete:true,eligible:true,measurementKey:7).acquired,"duplicate observations cannot manufacture motion")
        }
        check(dup.state.decreasingSteps==0 && close(dup.state.peak!.floatValue,0.95),"duplicate changed values ignored")
        for mode in 0..<4 {
            var r=Rig(60);_=r.step(0.95);_=r.step(0.80)
            if mode==0 {_=r.step(0.60,complete:false)}
            if mode==1 {_=r.step(0.60,eligible:false)}
            if mode==2 {_=r.step(0.60,methodChanged:true)}
            if mode==3 {r.helper.reset(at:r.time);_=r.step(0.60)}
            for _ in 0..<10 {check(!r.step(0.60).acquired && !r.helper.isActive,"method/context/reset rejects held closed recovery")}
            r.acquire()
            if mode==0 {_=r.step(0.60,complete:false)}
            if mode==1 {_=r.step(0.60,eligible:false)}
            if mode==2 {_=r.step(0.60,methodChanged:true)}
            if mode==3 {r.helper.reset(at:r.time)}
            check(!r.helper.isActive,"hard interruption retires an active reference")
        }
        // Quality/source key changes fence acquisition but never collapse an
        // established trigger range on the transition observation.
        var key=Rig(45);_=key.step(0.95,key:1);_=key.step(0.80,key:1)
        check(!key.step(0.60,key:2).acquired && !key.step(0.57,key:2).acquired,"key change cannot join two evidence streams")
        var unknown=Rig(45)
        for amount:Float in [0.95,0.80,0.60,0.55] {check(!unknown.step(amount,key:nil).acquired,"absent key cannot establish reference")}
        key=Rig(45);key.acquire();let before=key.helper.state.baseline!.floatValue
        check(close(key.step(0.10,key:99).baseline!,before),"active key transition keeps previous reference")
        let duplicate=key.helper.update(amount:0.05,observedAt:key.time,now:key.time+0.001,complete:true,eligible:true,measurementKey:99)
        check(close(duplicate.baseline!,before),"duplicate key-transition sample cannot lower reference")
        check(key.helper.state.baselineFrozen,"quality transition explicitly freezes serialized range")
        for amount:Float in [0.10,0.10,0.45,0.75,0.05] {check(close(key.step(amount,key:99).baseline!,before),"post-transition static/opening/closing samples cannot collapse frozen range")}
        for _ in 0..<6 {check(close(key.step(0.10,key:nil).baseline!,before),"unknown key cannot lower frozen active reference")}
        check(close(key.step(0.10,key:100).baseline!,before),"later key change cannot unfreeze reference")
        key.helper.reset(at:key.time);check(!key.helper.state.baselineFrozen && !key.helper.isActive,"explicit handback/reset retires frozen range")
        // Reviewer counterexample: a stationary lower estimate after a quality
        // change must not lower .90 press threshold to .70 and admit a rebound.
        var counterexample=Rig(45);_=counterexample.step(1,key:1);_=counterexample.step(0.85,key:1)
        check(counterexample.step(0.70,key:1).acquired,"counterexample first acquires .70 reference")
        _=counterexample.step(0.75,key:1);_=counterexample.step(0.50,key:2)
        let corrected=counterexample.step(0.50,key:2),rebound=counterexample.step(0.75,key:2)
        check(close(corrected.baseline!,0.70) && close(rebound.pressThreshold,0.90) && 0.75<rebound.pressThreshold,"stationary corrected estimate and rebound cannot cross collapsed threshold")
        for fault in 0..<10 {
            var r=Rig(45);r.acquire();let t=r.time+0.02
            var amount:Float=0.5,observed=t,now=t
            if fault==0 {amount = .nan};if fault==1 {amount = .infinity}
            if fault==2 {observed = .nan};if fault==3 {now = .infinity}
            if fault==4 {observed=t-0.101};if fault==5 {observed=t+0.021}
            if fault==6 {now=r.time-0.01;observed=now}
            if fault==7 {now=r.time+0.2;observed=now}
            if fault==8 {observed = -1;now = -1}
            if fault==9 {amount = 1.01}
            let out=r.helper.update(amount:amount,observedAt:observed,now:now,complete:true,eligible:true,measurementKey:7)
            check(!out.acquired && !r.helper.isActive,"invalid/stale/rollback/gap observation retires reference")
        }
        // Exact codec and state restoration preserve all evidence/key/timing
        // bits, including intermediate candidates and an acquired reference.
        var live=Rig(90),restored=Helper(),restores=0
        for i in 0..<500 {
            let phase=i%60
            let amount:Float=phase<10 ? 0.95:phase<30 ? 0.95-Float(phase-9)*0.02:phase<45 ? 0.95:0.55
            let key:UInt32?=i%123==0 ? nil:UInt32((i/90)%3)
            let prior=live.helper.state
            let bytes=try JSONEncoder().encode(prior)
            let decoded=try JSONDecoder().decode(Helper.State.self,from:bytes)
            check(prior==decoded && restored.restore(decoded),"raw scalar bit codec/restoration exact")
            let out=live.step(amount,key:key,complete:i%97 != 0,eligible:i%137 != 0)
            let replay=restored.update(amount:amount,observedAt:live.time,now:live.time,complete:i%97 != 0,eligible:i%137 != 0,measurementKey:key)
            check(out==replay && live.helper.state==restored.state,"restored helper reproduces exact next output/state")
            restores+=1
        }
        var active=Rig(45);active.acquire();let valid=active.helper.state
        for bad in 0..<9 {
            var state=valid
            switch bad {
            case 0:state.baseline=Helper.Word32(.nan)
            case 1:state.baseline=Helper.Word32(0.71)
            case 2:state.previousNow=Helper.Word64(.infinity)
            case 3:state.previousObservation=nil
            case 4:state.decreasingSteps=3
            case 5:state.cutoff=Helper.Word64(1)
            case 6:state.peak=Helper.Word32(0.9)
            case 7:state.baseline=nil;state.baselineFrozen=true
            default:state.previousNow=Helper.Word64(state.previousObservation!.doubleValue+0.11)
            }
            var rejected=Helper();check(!rejected.restore(state) && !rejected.isActive,"malformed replay state cannot install a reference")
        }
        if CommandLine.arguments.count>1 {try integrated(CommandLine.arguments[1])}
        print("\(checks) relative-rearm helper checks passed; \(acquiredCases) cadence trajectories and \(restores) exact scalar-state restorations. Starting bounds only; multi-step tracking corrections and physical usability remain unverified.")
    }
}
