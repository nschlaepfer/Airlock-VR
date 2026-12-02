import Foundation
import simd
@main enum RoomMotionContextTests {
    static var checks=0
    static func check(_ ok:Bool,_ why:String){checks+=1;if !ok{fatalError(why)}}
    static func main() {
        let identity=simd_quatf(angle:0,axis:SIMD3<Float>(0,1,0))
        var motion=KleptonHandMotion(),filter=KleptonHandPoseFilter()
        _=motion.update(position:.zero,orientation:identity,at:1,context:1)
        let correction=SIMD3<Float>(0.06,0,0),rotation=simd_quatf(angle:0.08,axis:SIMD3<Float>(0,1,0))
        let reset=motion.update(position:correction,orientation:rotation,at:1.02,context:2)
        check(reset.linear == .zero && reset.angular == .zero,"a room/recenter context correction must not become throw velocity")
        let deliberate=motion.update(position:correction+SIMD3(0.02,0,0),orientation:rotation,at:1.04,context:2)
        check(deliberate.linear.x>0.4 && deliberate.linear.x<0.6,"real movement resumes on the next sample")
        _=filter.update(position:.zero,orientation:identity,pinchClosing:false,gripping:false,at:1,context:1)
        let relocated=filter.update(position:correction,orientation:rotation,pinchClosing:true,gripping:false,at:1.02,context:2)!
        check(simd_distance(relocated.position,correction)<0.00001,"filter cannot drag a hand through coordinates from before recenter")
        check(abs(simd_dot(relocated.orientation.vector,rotation.vector))>0.99999,"orientation history also resets")
        let next=filter.update(position:correction+SIMD3(0.005,0,0),orientation:rotation,pinchClosing:false,gripping:false,at:1.04,context:2)!
        check(next.position.x>correction.x && next.position.x<correction.x+0.005,"same-context smoothing continues normally")
        var raw=KleptonHandMotion()
        _=raw.update(position:.zero,orientation:identity,at:1,context:1)
        check(raw.update(position:correction,orientation:rotation,at:1.02,context:1).linear.x>1,"legitimate fast movement in unchanged tracking space is retained")
        raw.reset();check(raw.update(position:correction,orientation:rotation,at:2,context:2).linear == .zero,"explicit loss still resets motion")
        print("\(checks) room-context motion checks passed; no physical throw result claimed.")
    }
}
