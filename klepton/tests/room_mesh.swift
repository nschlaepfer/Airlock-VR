import Foundation
import simd
@main enum RoomMeshTests {
    static var n=0
    static func check(_ ok:Bool,_ message:String){n+=1;if !ok{fatalError(message)}}
    static func quad(_ a:SIMD3<Float>,_ b:SIMD3<Float>,_ c:SIMD3<Float>,_ d:SIMD3<Float>)->[KleptonRoomTriangle] {
        [KleptonRoomTriangle(a,b,c)!,KleptonRoomTriangle(a,c,d)!]
    }
    static func main() {
        let floors=quad(SIMD3(-3,0,-2),SIMD3(3,0,-2),SIMD3(3,0,2),SIMD3(-3,0,2))
        var objects=quad(SIMD3(3,0,-2),SIMD3(3,2.5,-2),SIMD3(3,2.5,2),SIMD3(3,0,2))
        objects+=quad(SIMD3(0.5,0.75,-0.4),SIMD3(1.5,0.75,-0.4),SIMD3(1.5,0.75,0.4),SIMD3(0.5,0.75,0.4))
        let head=SIMD3<Float>(-1,1.6,0)
        let map=KleptonRoomMeshMap(floors:floors,obstacles:objects,head:head)!
        check(Float(map.width)*map.cellSize>6,"room coverage is derived from observed floor, not five feet")
        check(map.floorClearance(at:SIMD3(2.1,1.6,-1),radius:0.14)>0.4,"free space beyond the old square remains usable")
        check(map.floorClearance(at:SIMD3(1,1.6,0),radius:0.14)<0,"furniture footprint is excluded from walking space")
        let hit=map.nearestSurface(to:SIMD3(1,0.85,0),within:0.5)!
        check(abs(hit.distance-0.1)<0.0001 && abs(hit.point.y-0.75)<0.0001,"hand clearance uses actual 3D furniture surface")
        check(map.floorClearance(at:SIMD3(4,1.6,0),radius:0.14)<0,"unscanned space cannot become free floor")
        let still=KleptonRoomProximity.evaluate(map:map,head:SIMD3(2.4,1.6,-1),velocity:.zero,hands:[])
        let moving=KleptonRoomProximity.evaluate(map:map,head:SIMD3(2.4,1.6,-1),velocity:SIMD3(1.2,0,0),hands:[])
        check(moving.gameOpacity<still.gameOpacity,"approaching a wall reveals passthrough before arriving there")
        let nearHand=KleptonRoomProximity.evaluate(map:map,head:head,velocity:.zero,hands:[SIMD3(1,0.8,0)])
        check(nearHand.handWarning>0.2 && nearHand.headWarning<0.01,"hand warning is separate from head warning")
        check(nearHand.gameOpacity<=0.31,"hand contact reveals the nearby physical room")
        check(nearHand.handWarning<=0.22 && moving.headWarning<=0.28,"visual warnings have soft opacity caps")
        check(KleptonRoomProximity.evaluate(map:nil,head:head,velocity:.zero,hands:[]).gameOpacity==0,"unknown map shows passthrough")
        check(KleptonRoomMeshMap(floors:[],obstacles:objects,head:head)==nil,"no floor cannot be certified")
        check(KleptonRoomTriangle(.zero,.zero,.zero)==nil,"degenerate geometry rejected")
        check(KleptonRoomTriangle(SIMD3(.nan,0,0),SIMD3(1,0,0),SIMD3(0,1,0))==nil,"nonfinite geometry rejected")
        check(map.floorClearance(at:SIMD3(Float.greatestFiniteMagnitude,0,0),radius:0.14)<0,"huge coordinates fail closed without integer overflow")
        let disconnected=quad(SIMD3(-3,0,-2),SIMD3(-1,0,-2),SIMD3(-1,0,2),SIMD3(-3,0,2))
            + quad(SIMD3(1,0,-2),SIMD3(3,0,-2),SIMD3(3,0,2),SIMD3(1,0,2))
        let islands=KleptonRoomMeshMap(floors:disconnected,obstacles:[],head:SIMD3(-2,1.6,0))!
        check(islands.floorClearance(at:SIMD3(2,1.6,0),radius:0.14)<0,"disconnected scanned floor cannot bridge an unknown gap")
        let shift=SIMD3<Float>(5,0,-4)
        let moved=KleptonRoomMeshMap(floors:floors.map{KleptonRoomTriangle($0.a+shift,$0.b+shift,$0.c+shift)!},obstacles:objects.map{KleptonRoomTriangle($0.a+shift,$0.b+shift,$0.c+shift)!},head:head+shift)!
        check(abs(moved.floorClearance(at:head+shift,radius:0.14)-map.floorClearance(at:head,radius:0.14))<0.001,"physical-map translation keeps clearance coherent")
        let clipped=KleptonRoomMeshMap(floors:floors,obstacles:[],head:head,insideRoom:{$0.x<0})!
        check(clipped.floorClearance(at:SIMD3(1,1.6,0),radius:0.14)<0,"room containment clips observed floor from a different room")
        check(map.nearestSurface(to:SIMD3(-1,0.05,0),within:0.2)?.distance ?? 1 < 0.051,"floor participates in close-range hand/head surface checks")
        check(KleptonRoomGuard.evaluate(mesh:map,head:SIMD3(2.72,1.6,-1),velocity:SIMD3(1.5,0,0)).allowsTeleport==false,"predicted collision that reveals passthrough cancels teleport")
        var opacity=KleptonRoomOpacity(),clock=1.0
        check(opacity.update(1,at:clock,context:1)==0,"new room starts transparent")
        var last:Float=0
        for _ in 0..<90 {
            clock+=1.0/90
            let value=opacity.update(1,at:clock,context:1)
            check(value>=last && value-last<0.05,"game restoration is monotonic and gradual")
            last=value
        }
        check(last>0.96 && last<1,"restore filter converges toward game opacity")
        check(opacity.update(0.1,at:clock+0.01,context:1)==0.1,"new nearby obstacle reveals the room immediately")
        check(opacity.update(1,at:clock+0.02,context:2)<0.15,"context switch cannot flash the game opaque")
        check(opacity.update(1,at:clock+1,context:2)==0,"suspended frame stream returns through passthrough")
        check(opacity.update(.nan,at:clock+1.01,context:2)==0,"invalid opacity is transparent")
        let start=Date.timeIntervalSinceReferenceDate
        for i in 0..<10000 {_=map.nearestSurface(to:SIMD3(1,0.8+Float(i%10)*0.01,0),within:0.5)}
        print("\(n) room-mesh checks passed; 10k local surface queries: \((Date.timeIntervalSinceReferenceDate-start)*1000) ms on Mac. ARKit integration/physical accuracy remain unverified.")
    }
}
