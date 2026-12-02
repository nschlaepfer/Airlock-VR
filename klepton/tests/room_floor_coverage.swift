import Foundation
import simd

@main enum RoomFloorCoverageTests {
    static var checks=0,failures=0
    static func check(_ valid:Bool,_ reason:String) {
        checks+=1
        if !valid {failures+=1;if failures<=12 {print("FAIL: \(reason)")}}
    }
    static func rectangle(_ x0:Float,_ x1:Float,_ z0:Float = -2,_ z1:Float = 2)->[KleptonRoomTriangle] {
        let a=SIMD3<Float>(x0,0,z0),b=SIMD3<Float>(x1,0,z0),c=SIMD3<Float>(x1,0,z1),d=SIMD3<Float>(x0,0,z1)
        return [KleptonRoomTriangle(a,b,c)!,KleptonRoomTriangle(a,c,d)!]
    }
    static func main() {
        for gap:Float in [0.005,0.025,0.06,0.1] {
            for offset:Float in [0,0.007,0.021] {
                let l=offset-gap/2,r=offset+gap/2
                let floor=rectangle(-3,l)+rectangle(r,3)
                guard let map=KleptonRoomMeshMap(floors:floor,obstacles:[],head:SIMD3(-1,1.6,0)) else {check(false,"seed side should remain mapped");continue}
                check(map.floorClearance(at:SIMD3(1,1.6,0),radius:0.14)<0,"\(gap)m unknown strip cannot connect separate scanned islands")
                check(map.floorClearance(at:SIMD3(offset,1.6,0),radius:0)<0,"unknown strip itself cannot be clear")
                check(map.floorClearance(at:SIMD3(-1,1.6,0),radius:0.14)>0.4,"known seed side stays usable")
                let guardState=KleptonRoomGuard.evaluate(mesh:map,head:SIMD3(offset,1.6,0))
                check(guardState.gameOpacity==0 && !guardState.allowsTeleport,"unknown strip reveals real space and disallows teleport")
                // The legacy OpenVR rectangle must also lie entirely on the
                // reachable island, rather than span the sub-cell gap.
                let right=map.nativeArea.worldFromArea[3].x+map.nativeArea.sideLength/2
                check(right<=l,"native compatibility area cannot bridge an unknown strip")
            }
        }
        for offset:Float in [0,0.009,0.023] {
            let l=offset-0.012,r=offset+0.012
            let floor=rectangle(-3,l)+rectangle(r,3)+rectangle(l,r,-2,l)+rectangle(l,r,r,2)
            for copies in [1,3] {
                let geometry=Array(repeating:floor,count:copies).flatMap{$0}
                let map=KleptonRoomMeshMap(floors:geometry,obstacles:[],head:SIMD3(-1,1.6,0))!
                check(map.floorClearance(at:SIMD3(offset,1.6,offset),radius:0)<0,"small unobserved hole remains unknown despite overlapping mesh faces")
                check(map.floorClearance(at:SIMD3(offset+0.1,1.6,offset),radius:0.14)<0,"head footprint near unobserved hole is not certified clear")
                check(map.floorClearance(at:SIMD3(1,1.6,0),radius:0.14)>0.4,"observed route around a hole remains connected")
                for ix in 0..<15 {for iz in 0..<11 {
                    let x=Float(ix)*0.35-2.5,z=Float(iz)*0.35-1.75
                    let dx=max(0,l-x,x-r),dz=max(0,l-z,z-r)
                    let actual=min(sqrt(dx*dx+dz*dz),x+3,3-x,z+2,2-z)-0.14
                    check(map.floorClearance(at:SIMD3(x,1.6,z),radius:0.14)<=actual+0.000002,"clearance cannot exceed independent analytic distance to the hole or room edge")
                }}
            }
        }
        // Mesh tessellation must not introduce seams. Fill a room using strips
        // narrower than a cell, each split diagonally, in both winding orders.
        var tiled=[KleptonRoomTriangle]()
        for i in 0..<120 {let l=Float(i)*0.05-3,r=Float(i+1)*0.05-3;tiled+=rectangle(l,r)}
        for geometry in [rectangle(-3,3),tiled,tiled.map{KleptonRoomTriangle($0.c,$0.b,$0.a)!},tiled+rectangle(-3,3)] {
            guard let map=KleptonRoomMeshMap(floors:geometry,obstacles:[],head:SIMD3(-1,1.6,0)) else {check(false,"tiled contiguous room should be available");continue}
            for x:Float in [-2,-1,0,1,2] {for z:Float in [-1,0,1] {
                check(map.floorClearance(at:SIMD3(x,1.6,z),radius:0.14)>0.5,"contiguous triangle union cannot become artificial grid cracks")
            }}
        }
        // A translated physical coordinate origin must retain the hole.
        for shift in [SIMD3<Float>(5,0,-4),SIMD3(-12,0,7)] {
            for angle:Float in [0,0.37,1.2] {
                func transform(_ p:SIMD3<Float>)->SIMD3<Float> {
                    SIMD3(cos(angle)*p.x-sin(angle)*p.z,p.y,sin(angle)*p.x+cos(angle)*p.z)+shift
                }
                let floor=rectangle(-3,-0.012)+rectangle(0.012,3)
                let transformed=floor.map{KleptonRoomTriangle(transform($0.a),transform($0.b),transform($0.c))!}
                let map=KleptonRoomMeshMap(floors:transformed,obstacles:[],head:transform(SIMD3(-1,1.6,0)))!
                check(map.floorClearance(at:transform(SIMD3(0,1.6,0)),radius:0)<0,"origin translation/rotation preserves the physical unknown strip")
                check(map.floorClearance(at:transform(SIMD3(1,1.6,0)),radius:0.14)<0,"origin translation/rotation cannot reconnect an island")
                check(map.floorClearance(at:transform(SIMD3(-1,1.6,0)),radius:0.14)>0.3,"known floor stays usable across translated/rotated coordinates")
            }
        }
        print("\(checks) floor-coverage checks; \(failures) failures. Synthetic geometry, not a physical scan.")
        if failures != 0 {exit(1)}
    }
}
