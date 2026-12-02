import Foundation
import simd

@main enum RoomScanWorkTests {
    static var checks=0,failures=0
    static func check(_ ok:Bool,_ why:String) {
        checks+=1;if !ok {failures+=1;print("FAIL: \(why)")}
    }
    static func rectangle(_ x0:Float,_ x1:Float)->[KleptonRoomTriangle] {
        let a=SIMD3<Float>(x0,0,-2),b=SIMD3<Float>(x1,0,-2),c=SIMD3<Float>(x1,0,2),d=SIMD3<Float>(x0,0,2)
        return [KleptonRoomTriangle(a,b,c)!,KleptonRoomTriangle(a,c,d)!]
    }
    static func main() async {
        let base=rectangle(-3,3),head=SIMD3<Float>(-1,1.6,0)
        var slivers=[KleptonRoomTriangle]()
        for i in 0..<150 {let x=Float(i)*0.0005;slivers+=rectangle(x,x+0.0002)}
        let reference=KleptonRoomMeshMap(floors:base,obstacles:[],head:head)!
        for (name,triangles) in [("broad-first",base+slivers),("refinements-first",slivers+base)] {
            let start=ProcessInfo.processInfo.systemUptime
            let map=KleptonRoomMeshMap(floors:triangles,obstacles:[],head:head)
            print("\(name): available=\(map != nil), build_ms=\((ProcessInfo.processInfo.systemUptime-start)*1000)")
            check(map != nil,"redundant thin floor faces cannot exhaust fragmentation before a complete observed floor is considered")
            if let map {
                check(map.reachableCells==reference.reachableCells,"overlapping refinements cannot remove observed floor cells")
                for x:Float in [-2,-1,0,1,2] {for z:Float in [-1,0,1] {
                    let p=SIMD3<Float>(x,1.6,z)
                    check(abs(map.floorClearance(at:p,radius:0.14)-reference.floorClearance(at:p,radius:0.14))<0.000001,"same complete floor keeps the same clearance with redundant refinements")
                }}
            }
        }
        let fragmented=KleptonRoomMeshMap(floors:rectangle(-3,-0.5)+slivers,obstacles:[],head:head)
        check(fragmented != nil,"remote fragmented cells cannot erase proven clear floor around the user")
        let clean=KleptonRoomMeshMap(floors:rectangle(-3,-0.5),obstacles:[],head:head)!
        for x:Float in [-2.4,-1.8,-1.3,-0.9] {for z:Float in [-1,-0.5,0,0.5,1] {
            let p=SIMD3<Float>(x,1.6,z)
            check(abs((fragmented?.floorClearance(at:p,radius:0.14) ?? -.infinity)-clean.floorClearance(at:p,radius:0.14))<0.000002,
                  "retained known floor matches the independent clean-region reference")
        }}
        for (name,faces) in [("fragmented-last",rectangle(-3,-0.5)+slivers),("fragmented-first",slivers+rectangle(-3,-0.5))] {
            let start=ProcessInfo.processInfo.systemUptime
            let map=KleptonRoomMeshMap(floors:faces,obstacles:[],head:head)
            print("\(name): available=\(map != nil), build_ms=\((ProcessInfo.processInfo.systemUptime-start)*1000)")
            check(map != nil,"fragment order cannot erase the known component")
            for i in 0..<150 {
                // Alternate sampled slivers and their deliberately unobserved
                // gaps. Neither can become a traversable disconnected island.
                let p=SIMD3<Float>(Float(i)*0.0005+0.0001,1.6,0)
                check((map?.floorClearance(at:p,radius:0) ?? -.infinity)<0,"fragment-limited cell never becomes certified floor")
                check((map?.floorClearance(at:p+SIMD3(0.00025,0,0),radius:0) ?? -.infinity)<0,"discarding fragments cannot fill their unobserved gaps")
            }
        }
        check(KleptonRoomMeshMap(floors:rectangle(-3,-0.5)+slivers,obstacles:[],head:SIMD3(0.0001,1.6,0))==nil,
              "a user standing over unresolved coverage cannot borrow another component's clear floor")
        check((fragmented?.floorClearance(at:SIMD3(0.00035,1.6,0),radius:0) ?? -.infinity)<0,
              "genuinely unobserved sliver gaps remain unknown, including resource-limit failure")
        let task=Task.detached { () -> (Bool,Int) in
            var calls=0
            let map=KleptonRoomMeshMap(floors:base,obstacles:[],head:head,insideRoom:{_ in
                calls+=1
                if calls==1 {withUnsafeCurrentTask{$0?.cancel()}}
                return true
            })
            return (map==nil,calls)
        }
        let result=await task.value
        print("containment calls after cancellation at first call: \(result.1)")
        check(result.0,"cancelled scan cannot return a completed map")
        check(result.1<=2,"cancellation must stop room containment queries by the next cell")
        print("\(checks) scan work checks; \(failures) failures. Synthetic Mac geometry, not device performance.")
        if failures>0 {exit(1)}
    }
}
