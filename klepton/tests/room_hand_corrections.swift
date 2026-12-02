import Foundation
import simd

@main enum RoomHandCorrectionTests {
    static var checks=0,failures=0
    static func check(_ ok:Bool,_ why:String) {
        checks+=1;if !ok {failures+=1;if failures<=12 {print("FAIL: \(why)")}}
    }
    static func points(_ x:Float)->[SIMD3<Float>?] {
        (0..<6).map {SIMD3(x,1+Float($0)*0.02,0)}
    }
    static func main() {
        for hz in [60.0,90.0,120.0] {for direction:Float in [-1,1] {
            let dt=1/hz,t=1+dt
            for missing in -1..<3 {
                var motion=KleptonRoomHandMotion()
                let start=points(0),moving=points(direction*Float(dt))
                check(motion.update(points:start,at:1,context:7).isEmpty,"first sample has no forecast")
                let forecast=motion.update(points:moving,at:t,context:7)
                check(forecast.count==3,"wrist, thumb and index retain prediction")
                check(zip(forecast,moving).allSatisfy {abs($0.x-$1!.x-direction*0.12)<0.00001},"ordinary motion retains existing horizon")
                for _ in 0..<3 {check(motion.update(points:moving,at:t,context:7)==forecast,"identical samples preserve forecast")}
                var corrected=moving
                if missing<0 {corrected=points(-direction*0.2)} else {corrected[missing]=nil}
                check(motion.update(points:corrected,at:t,context:7).isEmpty,"a changed same-time sample cannot keep the old forecast")
                check(motion.update(points:corrected,at:t,context:7).isEmpty,"corrected duplicate retains the reset")
                let still=motion.update(points:corrected,at:t+dt,context:7)
                check(still==Array(corrected.prefix(3)).compactMap{$0},"correction does not invent next-frame movement")
                check(motion.update(points:moving,at:t+2*dt,context:8).isEmpty,"room/recenter change clears prediction")
                motion.reset()
                check(motion.update(points:moving,at:t+3*dt,context:8).isEmpty,"tracking loss resets history")
            }
            let floors=[KleptonRoomTriangle(SIMD3(-3,0,-3),SIMD3(3,0,-3),SIMD3(3,0,3))!,
                        KleptonRoomTriangle(SIMD3(-3,0,-3),SIMD3(3,0,3),SIMD3(-3,0,3))!]
            let wall=[KleptonRoomTriangle(SIMD3(direction,0,-2),SIMD3(direction,2,-2),SIMD3(direction,2,2))!,
                      KleptonRoomTriangle(SIMD3(direction,0,-2),SIMD3(direction,2,2),SIMD3(direction,0,2))!]
            let head=SIMD3<Float>(0,1.6,0)
            let map=KleptonRoomMeshMap(floors:floors,obstacles:wall,head:head)!
            var motion=KleptonRoomHandMotion()
            _=motion.update(points:points(direction*(0.82-Float(dt))),at:1,context:1)
            let approaching=motion.update(points:points(direction*0.82),at:t,context:1)
            check(KleptonRoomProximity.evaluate(map:map,head:head,velocity:.zero,hands:approaching).gameOpacity<0.5,
                  "fixture predicts a real approach to the observed wall")
            let corrected=points(direction*0.4)
            let forecast=motion.update(points:corrected,at:t,context:1)
            let proximity=KleptonRoomProximity.evaluate(map:map,head:head,velocity:.zero,hands:corrected.compactMap{$0}+forecast)
            check(proximity.gameOpacity==1 && proximity.handWarning==0,
                  "obsolete forecast cannot dim the game after a clear corrected hand pose")
        }}
        print("\(checks) hand-warning motion checks; \(failures) failures. Corrected samples are fault injection, not observed ARKit traces.")
        if failures>0 {exit(1)}
    }
}
