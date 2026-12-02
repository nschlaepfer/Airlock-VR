import Foundation
import simd

@main enum HandGripCacheTests {
    static var checks=0,failures=0
    static func check(_ ok:Bool,_ why:String) {checks+=1;if !ok {failures+=1;if failures<=12 {print("FAIL: \(why)")}}}
    static func open(_ hand:Int)->KleptonHandSample {
        let sign:Float=hand==0 ? -1:1
        func p(_ v:SIMD3<Float>)->SIMD3<Float>{SIMD3(v.x*sign,v.y,v.z)}
        let k=[SIMD3<Float>(-0.025,0.07,0),SIMD3(0,0.08,0),SIMD3(0.02,0.075,0),SIMD3(0.04,0.06,0)]
        return .init(tracked:true,wrist:.zero,thumb:p(SIMD3(-0.06,0.04,0)),indexMiddle:p(SIMD3(-0.025,0.085,0)),indexDistal:p(SIMD3(-0.025,0.105,0)),fingers:k.map{.init(base:p($0*0.5),knuckle:p($0),tip:p($0+SIMD3(0,0.08,0)))})
    }
    static func main() {
        for hand in 0...1 {for missing in 1...3 {
            let neutral=open(hand)
            var closed=neutral
            for i in 1...3 {closed.fingers[i].tip=(closed.fingers[i].base!+closed.fingers[i].knuckle!)*0.5}
            var stream=KleptonHandGestureStream()
            _=stream.update(neutral,hand:hand,observedAt:1,now:1,poseTracked:true)
            _=stream.update(closed,hand:hand,observedAt:1.02,now:1.02,poseTracked:true)
            check(stream.update(closed,hand:hand,observedAt:1.02,now:1.09,poseTracked:true).grip==0,"cached frames cannot complete a new grip dwell")
            check(stream.update(closed,hand:hand,observedAt:1.10,now:1.10,poseTracked:true).grip==1,"fresh observation establishes grip")
            let established=stream,scale=stream.handScale
            var partial=closed;partial.fingers[missing].tip=nil
            check(stream.update(partial,hand:hand,observedAt:1.17,now:1.17,poseTracked:true).grip==1,"missing joint briefly retains the existing hold")
            check(stream.update(partial,hand:hand,observedAt:1.17,now:1.179,poseTracked:true).grip==1,"cached hold remains inside the80ms allowance")
            check(stream.update(partial,hand:hand,observedAt:1.17,now:1.181,poseTracked:true).grip==0,"cached missing-joint hold expires against current time")
            check(stream.hasCurrentPose,"expired grip is not falsely reported as whole-hand tracking loss")
            check(stream.update(partial,hand:hand,observedAt:1.17,now:1.20,poseTracked:true).grip==0,"repeated observation cannot resurrect expired grip")
            _=stream.update(neutral,hand:hand,observedAt:1.175,now:1.205,poseTracked:true)
            _=stream.update(closed,hand:hand,observedAt:1.21,now:1.21,poseTracked:true)
            check(stream.update(closed,hand:hand,observedAt:1.28,now:1.28,poseTracked:true).grip==0,"late neutral from before expiry cannot rearm a released grip")
            _=stream.update(neutral,hand:hand,observedAt:1.30,now:1.30,poseTracked:true)
            _=stream.update(closed,hand:hand,observedAt:1.32,now:1.32,poseTracked:true)
            check(stream.update(closed,hand:hand,observedAt:1.40,now:1.40,poseTracked:true).grip==1,"fresh post-expiry neutral and close rearm normally")
            check(stream.handScale==scale,"expiry preserves hand calibration")

            var late=established
            check(late.update(partial,hand:hand,observedAt:1.17,now:1.20,poseTracked:true).grip==0,"delayed first missing observation cannot publish an already expired hold")
            var recovered=established
            _=recovered.update(partial,hand:hand,observedAt:1.17,now:1.17,poseTracked:true)
            check(recovered.update(closed,hand:hand,observedAt:1.19,now:1.19,poseTracked:true).grip==0,"first post-deadline recovery cannot skip expiry because no frame sampled its deadline")
            var timely=established
            _=timely.update(partial,hand:hand,observedAt:1.17,now:1.17,poseTracked:true)
            check(timely.update(closed,hand:hand,observedAt:1.175,now:1.19,poseTracked:true).grip==1,"evidence of recovery before deadline preserves a hold if no release was already published")
            var known=established
            check(known.update(closed,hand:hand,observedAt:1.10,now:1.195,poseTracked:true).grip==1,"known cached grip retains the separate100ms observation lease")
            check(known.update(closed,hand:hand,observedAt:1.10,now:1.201,poseTracked:true).grip==0,"known observation still releases at source staleness")
        }}
        print("\(checks) cached grip expiry checks; \(failures) failures. Synthetic timestamps and joints.")
        if failures>0 {exit(1)}
    }
}
