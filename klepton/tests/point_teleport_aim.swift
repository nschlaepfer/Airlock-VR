import Foundation
import simd
@main enum TeleportAimTests {
    static var checks=0,failures=0
    static func check(_ ok:Bool,_ why:String){checks+=1;if !ok{failures+=1;print("FAIL: \(why)")}}
    static func main() {
        for direction:SIMD3<Float> in [SIMD3(0,0,-1),SIMD3(1,-0.3,-1),SIMD3(0,1,0),SIMD3(0,-1,0)] {
            var gesture=KleptonTeleportGesture(pointing:true,pinch:1,fingersClear:true,rayOrigin:SIMD3(0.1,1.3,-0.4),rayDirection:simd_normalize(direction))
            let forward=gesture.aimOrientation.act(SIMD3(0,0,-1))
            check(simd_distance(forward,gesture.rayDirection)<0.00001,"raw action forward follows the physical finger")
            var filter=KleptonTeleportAim();_=filter.update(gesture,at:1)
            gesture.rayOrigin.x += 0.01
            let first=filter.update(gesture,at:1.02)!
            let duplicate=filter.update(gesture,at:1.02)!
            check(first.position==duplicate.position && first.orientation.vector==duplicate.orientation.vector,"duplicate observation cannot reset smoothing")
            check(filter.update(gesture,at:1.01)==nil,"out-of-order aim is rejected")
            check(filter.update(gesture,at:.nan)==nil,"invalid aim clock is rejected")
            filter.reset();let fresh=filter.update(gesture,at:2)!
            check(simd_distance(fresh.position,gesture.rayOrigin)<0.00001,"new gesture starts from its current position")
        }
        // A correction at the same observation timestamp must replace the old
        // ray, while genuinely duplicated samples must not advance smoothing.
        for direction:SIMD3<Float> in [SIMD3(0,0,-1),SIMD3(1,-0.3,-1),SIMD3(0,1,0),SIMD3(0,-1,0)] {
            for correction in 0..<3 {
                var gesture=KleptonTeleportGesture(pointing:true,pinch:1,fingersClear:true,rayOrigin:SIMD3(0.1,1.3,-0.4),rayDirection:simd_normalize(direction))
                var aim=KleptonTeleportAim()
                _=aim.update(gesture,at:10)
                gesture.rayOrigin.x+=0.01
                _=aim.update(gesture,at:10.02)
                if correction != 1 {gesture.rayOrigin+=SIMD3(0.015,-0.01,0.005)}
                if correction != 0 {gesture.rayDirection=simd_quatf(angle:0.18,axis:simd_normalize(SIMD3(1,0.3,0.1))).act(gesture.rayDirection)}
                let corrected=aim.update(gesture,at:10.02)!
                check(simd_distance(corrected.position,gesture.rayOrigin)<0.000001,"same-time correction replaces the old ray position")
                check(simd_distance(corrected.orientation.act(SIMD3(0,0,-1)),gesture.rayDirection)<0.000001,"same-time correction replaces the old ray direction")
                for _ in 0..<12 {
                    let duplicate=aim.update(gesture,at:10.02)!
                    check(duplicate.position==corrected.position && duplicate.orientation.vector==corrected.orientation.vector,"corrected duplicates preserve exactly the corrected ray")
                }
                var reference=KleptonTeleportAim();_=reference.update(gesture,at:10.02)
                for i in 1...8 {
                    gesture.rayOrigin.x+=0.001
                    gesture.rayDirection=simd_quatf(angle:0.001,axis:SIMD3(0,1,0)).act(gesture.rayDirection)
                    let a=aim.update(gesture,at:10.02+Double(i)*0.01)!
                    let b=reference.update(gesture,at:10.02+Double(i)*0.01)!
                    check(simd_distance(a.position,b.position)<0.000001 && simd_distance(a.orientation.vector,b.orientation.vector)<0.000001,"correction starts a fresh derivative baseline without extra smoothing history")
                }
            }
            for invalid in 0..<4 {
                var gesture=KleptonTeleportGesture(pointing:true,pinch:1,fingersClear:true,rayOrigin:SIMD3(0.1,1.3,-0.4),rayDirection:simd_normalize(direction))
                let valid=gesture
                var aim=KleptonTeleportAim();_=aim.update(gesture,at:20)
                switch invalid {
                case 0:gesture.rayOrigin.x = .nan
                case 1:gesture.rayOrigin.y = .infinity
                case 2:gesture.rayDirection = .zero
                default:gesture.rayDirection.x = .nan
                }
                check(aim.update(gesture,at:20)==nil,"invalid same-time correction cannot return a cached valid aim")
                let recovered=aim.update(valid,at:20.01)!
                check(simd_distance(recovered.position,valid.rayOrigin)<0.000001,"fresh valid aim recovers after a rejected correction")
            }
        }
        print("\(checks) finger-aim checks; \(failures) failures. Actual Alyx arc alignment remains unverified.")
        if failures>0 {exit(1)}
    }
}
