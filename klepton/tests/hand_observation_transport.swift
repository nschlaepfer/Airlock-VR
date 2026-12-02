import Foundation
import simd

// Exercise the same stream validity gate used before native pose publication.
// The real optical-frame C transport verifies that a new display timestamp
// cannot make a stale observation advertise a tracked wrist indefinitely.
@main enum HandObservationTransportTests {
    static var count=0
    static func check(_ value:Bool,_ why:String){count+=1;if !value{fatalError(why)}}
    static func open(_ hand:Int)->KleptonHandSample {
        let sign:Float=hand==0 ? -1:1
        func mirror(_ p:SIMD3<Float>)->SIMD3<Float>{SIMD3(p.x*sign,p.y,p.z)}
        let knuckles=[SIMD3<Float>(-0.025,0.07,0),SIMD3(0,0.08,0),SIMD3(0.02,0.075,0),SIMD3(0.04,0.06,0)]
        return .init(tracked:true,wrist:.zero,thumb:mirror(SIMD3(-0.06,0.04,0)),
            indexMiddle:mirror(SIMD3(-0.025,0.085,0)),indexDistal:mirror(SIMD3(-0.025,0.105,0)),
            fingers:knuckles.map{.init(base:mirror($0*0.5),knuckle:mirror($0),tip:mirror($0+SIMD3(0,0.08,0)))})
    }
    static func main() {
        for hand in 0...1 {
            kl_hand_frame_reset(Int32(hand))
            var stream=KleptonHandGestureStream(triggerMode:.pinch),filter=KleptonHandPoseFilter(),motion=KleptonHandMotion()
            let q=simd_quatf(angle:0,axis:SIMD3<Float>(0,1,0)),relaxed=open(hand)
            func step(_ sample:KleptonHandSample,_ observation:Double,_ now:Double,_ position:SIMD3<Float> = .zero,_ poseTracked:Bool=true)->(KleptonGestureOutput,Int32,SIMD3<Float>) {
                let input=stream.update(sample,hand:hand,observedAt:observation,now:now,poseTracked:poseTracked)
                let presentation=now+0.02
                var velocity=SIMD3<Float>.zero
                if stream.hasCurrentPose {
                    let pose=filter.update(position:position,orientation:q,pinchClosing:input.triggerClosing,gripping:input.grip>0.5,at:presentation)!
                    velocity=motion.update(position:pose.position,orientation:pose.orientation,at:presentation).linear
                    var joints=[Float](repeating:0,count:182)
                    joints[7]=pose.position.x;joints[8]=pose.position.y;joints[9]=pose.position.z;joints[13]=1
                    joints.withUnsafeBufferPointer {kl_hand_frame_publish_confidence(Int32(hand),presentation,2,2,$0.baseAddress)}
                } else {
                    filter.reset();motion.reset();kl_hand_frame_publish(Int32(hand),presentation,0,nil)
                }
                var frame=kl_hand_frame()
                let state=kl_hand_frame_read(Int32(hand),now,&frame)
                check((state==1)==stream.hasCurrentPose,"native tracking validity must agree with the observation gate")
                return(input,state,velocity)
            }
            check(step(relaxed,1,1).1==1,"fresh observed/predicted hand is present")
            check(step(relaxed,1.02,1.02,SIMD3(0.02,0,0)).2.x>0,"fresh motion has velocity")
            let stale=step(relaxed,1.02,1.13,SIMD3(0.1,0,0))
            check(stale.1<0 && stale.2 == .zero,"predicted pose and renewed display time cannot revive stale raw observations")
            check(stale.0.rawButtons(hand:hand)==0,"stale observation releases controls")
            let acquired=step(relaxed,1.15,1.15,SIMD3(0.15,0,0))
            check(acquired.1==1 && acquired.2 == .zero,"first reacquired pose cannot inject a throw velocity")
            check(step(relaxed,1.14,1.16).1<0,"out-of-order observation also invalidates pose publication")
            var absent=relaxed;absent.tracked=false
            check(step(absent,1.18,1.18).1<0,"untracked observed hand overrides a tracked prediction")
            check(step(relaxed,1.2,1.2,.zero,false).1<0,"lost prediction overrides a fresh observed hand")
            check(step(relaxed,1.3,1.22).1<0,"wrong-clock observations cannot publish a current pose")
            _=step(relaxed,1.24,1.24)
            _=step(relaxed,1.26,1.26)
            let calibration=stream.handScale
            var grip=relaxed
            for i in 1...3 {grip.fingers[i].tip=(grip.fingers[i].base!+grip.fingers[i].knuckle!)*0.5}
            _=step(grip,1.28,1.28)
            check(step(grip,1.36,1.36).0.grip==1,"deliberate established grasp fixture")
            var partial=grip;partial.fingers[2].tip=nil
            let brief=step(partial,1.38,1.38)
            check(brief.1==1 && brief.0.grip==1,"partial finger loss preserves tracked pose and brief established grip")
            let expired=step(partial,1.45,1.45)
            check(expired.1==1 && expired.0.grip==0,"expired finger grace releases grip without inventing complete hand loss")
            let lost=step(absent,1.47,1.47)
            check(lost.1<0 && lost.0.grip==0,"full hand loss immediately invalidates pose and controls")
            let recovered=step(grip,1.49,1.49,SIMD3(0.1,0,0))
            check(recovered.1==1 && recovered.0.grip==0 && recovered.2 == .zero,"closed recovery neither grabs nor throws automatically")
            check(stream.handScale==calibration,"transport recovery preserves calibration")
            stream.resetControls(at:1.50)
            check(stream.hasCurrentPose,"control-only ownership reset does not hide a physically tracked hand")
            check(step(grip,1.49,1.51).1==1,"fresh cached geometry stays visible while control rearming waits")
            let gap=step(relaxed,1.8,1.8,SIMD3(0.2,0,0))
            check(gap.1==1 && gap.2 == .zero && gap.0.rawButtons(hand:hand)==0,"render gap resets controls and motion while retaining fresh known pose")
        }
        print("\(count) hand observation/pose transport checks passed with real C frame validation; no headset or physical throw tested.")
    }
}
