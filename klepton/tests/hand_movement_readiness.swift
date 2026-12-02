import Foundation
import simd

// Join the real hand transport/gesture stream, movement feedback and startup
// latch. Synthetic joint availability, not an ARKit or physical-headset test.
@main enum HandMovementReadinessTests {
    static var checks=0,failures=0
    static func check(_ value:Bool,_ why:String) {
        checks+=1
        if !value {failures+=1;if failures<=12 {print("FAIL: \(why)")}}
    }
    static func sample(valid:UInt32,tracked:UInt32)->KleptonHandSample {
        var poses=[Float](repeating:0,count:182)
        for i in 1..<26 {poses[i*7]=Float(i)*0.002;poses[i*7+1]=Float(i)*0.004;poses[i*7+6]=1}
        return .init(joints:.init(poses:poses,valid:valid,tracked:tracked))
    }
    static func main() {
        let partial=sample(valid:2,tracked:2),full=sample(valid:KleptonHandJoints.mask,tracked:KleptonHandJoints.mask)
        let inferred=sample(valid:KleptonHandJoints.mask,tracked:2)
        var feedback=KleptonMovementFeedback(),streams=[KleptonHandGestureStream(triggerMode:.pinch),KleptonHandGestureStream(triggerMode:.pinch)]
        var t=1.0;let status=KleptonMovementStatus.shared;status.begin(580)
        func step(_ samples:[KleptonHandSample],_ intent:KleptonTeleportIntent.Output?=nil)->KleptonMovementFrame {
            t+=0.1
            for h in 0..<2 {
                let out=streams[h].update(samples[h],hand:h,observedAt:t,now:t,poseTracked:samples[h].tracked)
                if samples[h].thumb==nil {check(out.trigger==0 && out.grip==0 && out.triggerDiagnostic == .missingJoints,"wrist-only observations cannot supply gestures")}
            }
            let visible=samples.filter{$0.tracked}.count
            #if LEGACY_HAND_READINESS
            let f=feedback.update(room:.available,guardAllows:true,hands:visible,teleportEnabled:true,claimsGesture:false,intent:intent,at:t)
            #else
            let f=feedback.update(room:.available,guardAllows:true,hands:visible,teleportEnabled:true,claimsGesture:false,intent:intent,at:t,handsReady:samples.filter{$0.hasGestureJoints}.count)
            #endif
            status.publish(f,session:580);return f
        }
        for _ in 0..<9 {
            let f=step([partial,partial]);check(f.handsVisible==2,"wrist visibility retained")
            check(!f.readyForGame,"missing fingers cannot advertise movement readiness")
        }
        check(!status.startupReady(at:t),"partial fingers cannot automatically close startup guidance")
        #if !LEGACY_HAND_READINESS
        check(step([partial,partial]).cue == .showFingers,"partial fingers have actionable guidance")
        check(full.hasGestureJoints && inferred.hasGestureJoints,"inferred but valid joints remain usable")
        check(!partial.hasGestureJoints,"wrist-only geometry is partial")
        for slot in [1,2,3,5,6,7,8,9,10,11,12,15,16,17,20,21,22,25] {
            let s=sample(valid:KleptonHandJoints.mask & ~(1<<slot),tracked:KleptonHandJoints.mask)
            check(!s.hasGestureJoints,"missing required joint blocks full-hand readiness")
        }
        var malformed=full;malformed.fingers[0].tip=SIMD3(.nan,0,0)
        check(!malformed.hasGestureJoints,"nonfinite direct sample is not ready")
        malformed=full;malformed.fingers=[];check(!malformed.hasGestureJoints,"missing finger list is not ready")
        #endif
        let recovered=step([full,inferred]);check(recovered.readyForGame,"valid inferred geometry can recover")
        check(!status.startupReady(at:t),"recovery must settle before automatic handoff")
        for _ in 0..<8 {_=step([full,inferred])}
        check(status.startupReady(at:t),"settled finger geometry permits handoff")
        for _ in 0..<31 {_=step([full,inferred])}
        check(step([full,inferred]).cue == .quiet,"initial teleport hint expires")
        let brief=step([full,partial]);check(!brief.readyForGame,"partial loss removes readiness immediately")
        #if !LEGACY_HAND_READINESS
        check(brief.cue == .quiet,"brief finger loss shares visual grace")
        for _ in 0..<3 {_=step([full,partial])}
        check(step([full,partial]).cue == .showFingers,"sustained partial loss explains recovery")
        check(step([full,partial],.init(aiming:true,phase:.aiming)).cue == .aim,"valid pointing-hand intent keeps precedence")
        check(!status.startupReady(at:t),"valid intent does not invent two-hand startup readiness")
        check(step([full,inferred]).cue == .quiet,"finger recovery does not replay the initial teleport hint")
        _=step([full,partial])
        #endif
        status.requestContinue();check(status.startupReady(at:t),"explicit continue remains available with confirmed physical space")
        status.end(580)
        print("\(checks) hand-geometry/readiness checks; \(failures) failures. No headset/game.")
        if failures>0 {exit(1)}
    }
}
