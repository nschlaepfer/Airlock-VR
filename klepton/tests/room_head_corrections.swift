import Foundation
import simd

@main enum RoomHeadCorrectionTests {
    static var checks=0,failures=0
    static func check(_ ok:Bool,_ why:String) {
        checks+=1;if !ok {failures+=1;if failures<=10 {print("FAIL: \(why)")}}
    }
    static func main() {
        let floors=[KleptonRoomTriangle(SIMD3(-3,0,-2),SIMD3(3,0,-2),SIMD3(3,0,2))!,
                    KleptonRoomTriangle(SIMD3(-3,0,-2),SIMD3(3,0,2),SIMD3(-3,0,2))!]
        let head=SIMD3<Float>(2.5,1.6,0)
        let map=KleptonRoomMeshMap(floors:floors,obstacles:[],head:head)!
        let still=KleptonRoomGuard.evaluate(mesh:map,head:head)
        check(still.gameOpacity>0.99 && still.allowsTeleport,"fixture is clear for a stationary head")
        for hz in [60.0,90.0,120.0] {
            let dt=1/hz
            for correction:Float in [-0.04,-0.005,0.005,0.04] {
                var motion=KleptonRoomHeadMotion()
                var velocity=SIMD3<Float>.zero
                for i in 0...6 {
                    let p=head-SIMD3(correction+Float(6-i)*0.01,0,0)
                    velocity=motion.update(position:p,at:1+Double(i)*dt,context:1)
                }
                check(velocity.x>0,"ordinary walking establishes positive velocity")
                let time=1+6*dt
                let corrected=motion.update(position:head,at:time,context:1)
                check(corrected == .zero,"same-time changed position is a correction, not a duplicate")
                for _ in 0..<3 {
                    check(motion.update(position:head,at:time,context:1) == .zero,"genuine duplicates retain the corrected baseline")
                }
                let settled=motion.update(position:head,at:time+dt,context:1)
                check(settled == .zero,"correction cannot become velocity on the next frame")
                let guardState=KleptonRoomGuard.evaluate(mesh:map,head:head,velocity:settled)
                check(guardState.gameOpacity==still.gameOpacity && guardState.allowsTeleport==still.allowsTeleport,
                      "stationary corrected tracking cannot invent an approaching-wall warning")
                let resumed=motion.update(position:head+SIMD3(0.01,0,0),at:time+2*dt,context:1)
                check(resumed.x>0 && resumed.y==0 && resumed.z==0,"new real motion after correction resumes prediction")
                check(motion.update(position:head+SIMD3(0.01,0,0),at:time+2*dt,context:1)==resumed,"duplicate of real movement does not damp prediction")
            }
        }
        print("\(checks) head-correction checks; \(failures) failures. Fault injection, not an observed ARKit trace.")
        if failures>0 {exit(1)}
    }
}
