import Foundation
import simd
@main enum RoomGuardTests {
    static var checks=0
    static func check(_ ok:Bool,_ why:String){checks+=1;if !ok{fatalError(why)}}
    static func main() {
        for yaw:Float in [0,0.7,1.57] {
            var transform=simd_float4x4(simd_quatf(angle:yaw,axis:SIMD3(0,1,0)));transform[3]=SIMD4(2,0.1,-3,1)
            let area=KleptonRoomArea(worldFromArea:transform)!
            func world(_ p:SIMD3<Float>)->SIMD3<Float>{let w=transform*SIMD4(p,1);return SIMD3(w.x,w.y,w.z)}
            let centre=world(SIMD3(0,1.6,0))
            let inside=KleptonRoomGuard.evaluate(area:area,head:centre)
            check(inside.opacity==0 && inside.gameOpacity==1 && inside.allowsTeleport,"centre stays unobstructed")
            let hand=KleptonRoomGuard.evaluate(area:area,head:centre,hands:[world(SIMD3(0.73,1,0))])
            check(hand.opacity>0.8 && hand.urgent && hand.gameOpacity==1,"nearby hand reveals grid without fading the game")
            check(hand.wallOpacity.y>0.8 && hand.wallOpacity.x==0 && hand.wallOpacity.z==0 && hand.wallOpacity.w==0,"only the nearby right edge lights for the hand, including rotated rooms")
            let reach=KleptonRoomGuard.evaluate(area:area,head:centre,hands:[world(SIMD3(0.45,1,0))])
            check(reach.opacity==0,"ordinary reach stays quiet with the shorter hand-warning range")
            let warning=KleptonRoomGuard.evaluate(area:area,head:world(SIMD3(0.55,1.6,0)))
            check(warning.opacity>0 && warning.gameOpacity>0 && warning.gameOpacity<1,"head reveals room before physical edge")
            let outside=KleptonRoomGuard.evaluate(area:area,head:world(SIMD3(0.8,1.6,0.8)))
            check(outside.gameOpacity==0 && !outside.allowsTeleport && outside.urgent,"outside corner reveals room and prevents teleport")
            check(area.fitsRoom{p in let q=transform.inverse*SIMD4(p,1);return abs(q.x)<1 && abs(q.z)<1},"room containment uses transformed world samples")
            check(!area.fitsRoom{p in let q=transform.inverse*SIMD4(p,1);return !(abs(q.x)<0.05 && abs(q.z)<0.05)},"interior concavity cannot pass corner-only checks")
        }
        let area=KleptonRoomArea(worldFromArea:matrix_identity_float4x4)!
        for head:SIMD3<Float>? in [nil,SIMD3(.nan,1,0)] {
            let g=KleptonRoomGuard.evaluate(area:area,head:head)
            check(g.gameOpacity==0 && !g.allowsTeleport,"missing or invalid head reveals passthrough")
        }
        check(KleptonRoomGuard.evaluate(area:nil,head:SIMD3(0,1.6,0)).gameOpacity==0,"unavailable anchor reveals passthrough")
        var fade=KleptonBoundaryFade()
        _=fade.update(.zero,at:1)
        let gentle=fade.update(SIMD4(0.5,0,0,0),at:1.02)
        check(gentle.x>0 && gentle.x<0.5 && gentle.y==0,"nonurgent edge fades in locally")
        let urgent=fade.update(SIMD4(0.95,0,0,0),at:1.03)
        check(urgent.x==0.95,"urgent warning appears immediately")
        let leaving=fade.update(.zero,at:1.05)
        check(leaving.x>0.7 && leaving.x<0.95,"edge fades away without flicker")
        check(fade.update(.zero,at:2) == .zero,"tracking gap discards a stale visual fade")
        print("\(checks) physical-boundary policy checks passed; no surveyed room or headset result.")
    }
}
