import Foundation
import simd
@main enum RoomSurfaceSearchTests {
    static var checks=0
    static var seed:UInt64=0x53ad129b
    static func random()->Float {seed=seed &* 6364136223846793005 &+ 1;return Float(seed>>40)/Float(1<<24)}
    static func check(_ ok:Bool,_ why:String){checks+=1;if !ok{fatalError(why)}}
    static func main() async {
        let floor=[KleptonRoomTriangle(SIMD3(-4,0,-4),SIMD3(4,0,-4),SIMD3(4,0,4))!,KleptonRoomTriangle(SIMD3(-4,0,-4),SIMD3(4,0,4),SIMD3(-4,0,4))!]
        var obstacles=[KleptonRoomTriangle]()
        for _ in 0..<400 {
            let a=SIMD3<Float>(random()*7-3.5,2+random(),random()*7-3.5)
            let b=a+SIMD3(random()*0.4+0.01,random()*0.1,random()*0.1)
            let c=a+SIMD3(random()*0.1,random()*0.2,random()*0.4+0.01)
            if let t=KleptonRoomTriangle(a,b,c) {obstacles.append(t)}
        }
        // Large spanning, repeated/coincident, skinny and vertical surfaces.
        obstacles.append(KleptonRoomTriangle(SIMD3(3,0,-4),SIMD3(3,3,-4),SIMD3(3,3,4))!)
        obstacles.append(KleptonRoomTriangle(SIMD3(-4,2.1,-4),SIMD3(4,2.1,-4),SIMD3(4,2.1,4))!)
        obstacles.append(obstacles[0]);obstacles.append(obstacles[0])
        obstacles.append(KleptonRoomTriangle(SIMD3(-2,2.3,0),SIMD3(2,2.3,0),SIMD3(2,2.3001,0.0001))!)
        let geometry=obstacles+floor
        let map=KleptonRoomMeshMap(floors:floor,obstacles:obstacles,head:SIMD3(0,1.6,0))!
        for _ in 0..<2000 {
            let p=SIMD3<Float>(random()*10-5,random()*4,random()*10-5),radius=random()*1.99+0.01
            let brute=geometry.map{simd_distance($0.closest(to:p),p)}.min()!
            let actual=map.nearestSurface(to:p,within:radius)
            check((actual != nil)==(brute<radius),"BVH hit/miss differs from exhaustive original triangle distance")
            if let actual {
                check(abs(actual.distance-brute)<0.00002,"BVH pruning cannot enlarge or reduce physical clearance")
                check(abs(simd_distance(actual.point,p)-actual.distance)<0.00002,"reported point and distance must agree")
            }
        }
        for p in [SIMD3<Float>(.nan,0,0),SIMD3(.infinity,0,0),SIMD3(Float.greatestFiniteMagnitude,0,0)] {
            check(map.nearestSurface(to:p,within:1)==nil,"invalid query is rejected")
        }
        for radius:Float in [0,-1,.nan,.infinity,3] {
            check(map.nearestSurface(to:.zero,within:radius)==nil,"invalid radius is rejected")
        }
        check(map.nearestSurface(to:SIMD3(0,0.25,0),within:0.25)==nil,"exact radius boundary retains strict inclusion contract")
        check(map.nearestSurface(to:SIMD3(0,0.249,0),within:0.25) != nil,"surface just inside query radius is found")
        let task=Task {
            do {try await Task.sleep(for:.seconds(30))} catch {}
            return KleptonRoomMeshMap(floors:floor,obstacles:obstacles,head:SIMD3(0,1.6,0))==nil
        }
        task.cancel()
        check(await task.value,"cancelled scan must not build or return a room map")
        print("\(checks) exact surface-search checks passed against exhaustive distances; synthetic geometry, no headset measurement.")
    }
}
