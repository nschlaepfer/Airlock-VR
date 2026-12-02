import Foundation
import simd

// Compile with wrappers extracted by regression94/aim-audit/run_pose_separation.py
// from the exact before/after Controllers arbitration blocks. This deliberately
// executes production call-site policy, rather than restating the removed OR.
// Pure host geometry is not a headset latency or weapon-ownership measurement.
@main enum PewPoseSeparationTests {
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


    struct Pipeline {
        var streams=[KleptonHandGestureStream(triggerMode:.pinch),KleptonHandGestureStream(triggerMode:.pinch)]
        var pew=KleptonPewPew(),filter=KleptonHandPoseFilter(),motion=KleptonHandMotion()
    }
    struct Step {
        var input:KleptonGestureOutput
        var rawMapperClosing:Bool
        var state:KleptonPewPew.TraceState
        var fire:KleptonPewPew.Output
        var decision:KleptonFireDeliveryPolicy.Decision
        var p:SIMD3<Float>,q:simd_quatf,v:SIMD3<Float>,w:SIMD3<Float>,known:Bool
    }
    static func step(_ pipe:inout Pipeline,before:Bool,sample:KleptonHandSample,hand:Int,
                     observed:Double,now:Double,poseTime:Double,context:UInt64,
                     p:SIMD3<Float>,q:simd_quatf,enabled:Bool=true)->Step {
        var input=pipe.streams[hand].update(sample,hand:hand,observedAt:observed,now:now,poseTracked:true)
        let mapperClosing=input.triggerClosing
        let fire=enabled ? pipe.pew.update(sample,side:hand,scale:pipe.streams[hand].handScale,
                                            observedAt:observed,now:now,context:context):KleptonPewPew.Output()
        if before {klPewPoseBeforeArbitration(&input,handGestures:&pipe.streams,fire:fire,hand:hand,weaponHand:hand,pewPewEnabled:enabled)}
        else {klPewPoseAfterArbitration(&input,handGestures:&pipe.streams,fire:fire,hand:hand,weaponHand:hand,pewPewEnabled:enabled)}
        input.opticalFireMode=enabled
        let filtered=pipe.filter.update(position:p,orientation:q,pinchClosing:input.triggerClosing,
                                        gripping:input.grip>0.5 || input.stickTouched,at:poseTime,context:context)!
        let motion=pipe.motion.update(position:filtered.position,orientation:filtered.orientation,at:poseTime,context:context)
        let decision=KleptonFireDeliveryPolicy.evaluate(fire:fire,controls:input,enabled:enabled,
                                                       poseReady:true,blocked:false,reserved:false,interrupted:false)
        input.opticalFire=decision.opticalFire
        return .init(input:input,rawMapperClosing:mapperClosing,state:pipe.pew.traceState(),fire:fire,
                     decision:decision,p:filtered.position,q:filtered.orientation,v:motion.linear,w:motion.angular,known:motion.known)
    }
    static func raw(_ s:Step,_ hand:Int)->[UInt32] {
        // Every published scalar/button/touch channel, plus all source action
        // booleans. triggerClosing is internal and intentionally not a channel.
        [s.input.rawButtons(hand:hand),s.input.rawTouches(hand:hand),s.input.trigger.bitPattern,
         s.input.grip.bitPattern,s.input.stick.x.bitPattern,s.input.stick.y.bitPattern,
         s.input.primary ? 1:0,s.input.secondary ? 1:0,s.input.menu ? 1:0,
         s.input.stickClick ? 1:0,s.input.stickTouched ? 1:0,s.input.opticalFire ? 1:0,
         s.input.opticalFireMode ? 1:0]
    }
    static func words(_ p:SIMD3<Float>,_ q:simd_quatf)->[UInt32] {
        [p.x.bitPattern,p.y.bitPattern,p.z.bitPattern,q.imag.x.bitPattern,q.imag.y.bitPattern,q.imag.z.bitPattern,q.real.bitPattern]
    }
    static func main()throws {
        let source=try String(contentsOfFile:CommandLine.arguments[1],encoding:.utf8)
        let open=try read("Open",source),fist=try read("Fist",source)
        var reports=[[String:Any]]()
        var nativeParity=0,stateParity=0,afterPoseParity=0,beforeDifferences=0,pinchLatched=0,duplicateChecks=0
        let scenarios=["settled_closed","settling_closed","settling_grip","duplicate_observation","duplicate_pose","context_reset","real_pinch","pew_disabled_pinch"]
        for hand in 0...1 {for angle:Float in [0,1.3] {for scenario in scenarios {
            let rotation=simd_quatf(angle:angle,axis:simd_normalize(SIMD3<Float>(1,2,3)))
            let n=model(open[hand],fist[hand],index:0),allOpen=model(open[hand],open[hand],index:0)
            let inward=simd_normalize(simd_cross(n[7]-n[1],n[22]-n[1]))*(hand==0 ? Float(-1):Float(1))
            let hinge=simd_normalize(simd_cross(simd_normalize(n[12]-n[1]),inward))
            let curl=simd_quatf(angle:Float.pi*0.44,axis:hinge)
            var pulled=n;for i in [9,10] {pulled[i]=n[8]+curl.act(n[i]-n[8])}
            check((1..<26).filter{![9,10].contains($0)}.allSatisfy{n[$0]==pulled[$0]},"index-only fixture fixes wrist/palm/support/MCP/PIP")
            for (a,b) in [(7,8),(8,9),(9,10)] {check(abs(simd_distance(n[a],n[b])-simd_distance(pulled[a],pulled[b]))<1e-7,"index segment length preserved")}
            func sample(_ points:[SIMD3<Float>])->KleptonHandSample {
                var raw=[Float](repeating:0,count:182)
                for i in 1..<26 {let p=rotation.act(points[i])+SIMD3<Float>(1,0.4,-1)
                    raw.replaceSubrange(i*7..<(i*7+7),with:[p.x,p.y,p.z,0,0,0,1])}
                return KleptonHandSample(joints:.init(poses:raw,valid:KleptonHandJoints.mask,tracked:KleptonHandJoints.mask))
            }
            let neutral=sample(n),pull=sample(pulled),opened=sample(allOpen)
            var pinched=opened;pinched.thumb=opened.fingers[0].tip
            let isPinch=scenario.hasSuffix("pinch"),enabled=scenario != "pew_disabled_pinch"
            var old=Pipeline(),new=Pipeline(),reference=KleptonHandPoseFilter(),referenceMotion=KleptonHandMotion()
            var peakDifference:Float=0,recognizedFrames=0,pinchFrames=0,heldGripFrames=0,rows=[[String:Any]]()
            var lastObserved=1.0,lastPoseTime=1.0,lastSample=neutral,lastQ=rotation
            for i in 0..<48 {
                let now=1+Double(i)/90,context:UInt64=scenario=="context_reset" && i>=23 ? 2:1
                let duplicateObservation=scenario=="duplicate_observation" && i%2==1
                let duplicatePose=scenario=="duplicate_pose" && i%2==1
                let observation=duplicateObservation ? lastObserved:now
                let changed=scenario=="context_reset" && i==23
                if changed {old.streams[hand].resetControls(at:now);new.streams[hand].resetControls(at:now);old.pew.reset(at:now);new.pew.reset(at:now)}
                let isPull=i>=18 && i<36
                var s=isPinch ? (isPull ? pinched:opened):(i<8 && scenario=="settling_grip" ? opened:(isPull ? pull:neutral))
                if duplicateObservation {s=lastSample}
                let rawAngle:Float=scenario != "settled_closed" && i>=16 ? 0.05:0
                var q=rotation*simd_quatf(angle:rawAngle,axis:SIMD3<Float>(0,1,0))
                let poseTime=duplicatePose ? lastPoseTime:now
                if duplicatePose {q=lastQ}
                let p=SIMD3<Float>(0.1,1.2,-0.4)
                let a=step(&old,before:true,sample:s,hand:hand,observed:observation,now:now,poseTime:poseTime,context:context,p:p,q:q,enabled:enabled)
                let b=step(&new,before:false,sample:s,hand:hand,observed:observation,now:now,poseTime:poseTime,context:context,p:p,q:q,enabled:enabled)
                check(raw(a,hand)==raw(b,hand),"native controls identical before/after");nativeParity+=1
                check(a.state==b.state && KleptonPewPew.TraceOutput(a.fire)==KleptonPewPew.TraceOutput(b.fire),"exact recognizer state/output parity");stateParity+=1
                check(a.decision==b.decision && a.input.triggerDiagnostic==b.input.triggerDiagnostic,"delivery policy and trigger diagnostic unchanged")
                check(b.input.triggerClosing==b.rawMapperClosing,"Pew-only closure cannot acquire pinch latch")
                let ref=reference.update(position:p,orientation:q,pinchClosing:b.rawMapperClosing,
                                         gripping:b.input.grip>0.5 || b.input.stickTouched,at:poseTime,context:context)!
                let vel=referenceMotion.update(position:ref.position,orientation:ref.orientation,at:poseTime,context:context)
                check(words(b.p,b.q)==words(ref.position,ref.orientation) && b.v==vel.linear && b.w==vel.angular && b.known==vel.known,"after pose/motion equals genuine mapper-closing reference exactly");afterPoseParity+=1
                let difference=2*simd_length((a.q.inverse*b.q).imag);peakDifference=max(peakDifference,difference)
                if difference>1e-5 {beforeDifferences+=1}
                if b.fire.pressed {recognizedFrames+=1}
                if b.input.trigger>=0.75 {pinchFrames+=1}
                if b.input.grip>=0.75 {heldGripFrames+=1}
                if isPinch {
                    check(words(a.p,a.q)==words(b.p,b.q) && a.v==b.v && a.w==b.w && a.known==b.known,"genuine pinch pose/motion unchanged exactly")
                    if i==18 && b.input.triggerClosing {let error=2*simd_length((b.q.inverse*q).imag);if error>1e-4 {pinchLatched+=1}}
                }
                if duplicateObservation || duplicatePose {duplicateChecks+=1}
                if i>=16 && i<=33 {rows.append(["frame":i,"time":now,"observation":observation,"poseTime":poseTime,"context":context,"grip":b.input.grip,"rawChannels":raw(b,hand),"mapperClosing":b.rawMapperClosing,"beforeClosing":a.input.triggerClosing,"afterClosing":b.input.triggerClosing,"pewPressed":b.fire.pressed,"pewGate":b.fire.gate.rawValue,"beforeAfterRadians":difference,"beforePoseWords":words(a.p,a.q),"afterPoseWords":words(b.p,b.q),"beforeAngular":(0..<3).map{a.w[$0]},"afterAngular":(0..<3).map{b.w[$0]}])}
                lastObserved=observation;lastPoseTime=poseTime;lastSample=s;lastQ=q
            }
            if isPinch {check(pinchFrames>0,"real thumb-index pinch actually publishes selection trigger")}
            else {check(recognizedFrames>0,"index-only pull reaches actual Pew pressed")}
            if scenario=="settling_grip" {check(heldGripFrames>0 && peakDifference<1e-6,"armed grip path unchanged")}
            if scenario=="settling_closed" {check(peakDifference>0.005,"before caller reproduces residual-error latch")}
            if scenario=="settled_closed" {check(peakDifference<1e-6,"fixed settled pose unaffected")}
            reports.append(["scenario":scenario,"hand":hand,"rotation":angle,"maximumBeforeAfterRadians":peakDifference,"recognizedFrames":recognizedFrames,"pinchFrames":pinchFrames,"gripFrames":heldGripFrames,"rows":rows])
        }}}
        check(pinchLatched==8,"both hands/rotations and enabled/disabled routes retain real pinch latch")
        check(beforeDifferences>0,"counterexample exists before removing only Pew-to-pinch OR")
        let result:[String:Any]=["checks":checks,"failures":failures,"nativeControlParity":nativeParity,"exactPewStateParity":stateParity,"exactAfterPoseMotionParity":afterPoseParity,"beforeDivergentFrames":beforeDifferences,"realPinchLatchWitnesses":pinchLatched,"duplicateFrames":duplicateChecks,"cases":reports,"scope":"Pure source-backed synthetic host input; no ARKit/native game/device execution, physical benefit or shots claimed."]
        try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:CommandLine.arguments[2]))
        print("\(checks) source-backed Pew/pose checks; \(failures) failures. Native-channel and exact recognizer parity: \(nativeParity)/\(stateParity).")
        if failures>0 {exit(1)}
    }
}
