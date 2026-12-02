import Foundation
import simd

@main enum RoomFloorDistanceTests {
    static var checks=0,failures=0
    static func check(_ ok:Bool,_ message:String) {
        checks+=1
        if !ok {failures+=1;if failures<=12 {print("FAIL: \(message)")}}
    }
    static func quad(_ a:SIMD3<Float>,_ b:SIMD3<Float>,_ c:SIMD3<Float>,_ d:SIMD3<Float>)->[KleptonRoomTriangle] {
        [KleptonRoomTriangle(a,b,c)!,KleptonRoomTriangle(a,c,d)!]
    }
    static func main() {
        let floor=quad(SIMD3(-1.5,0,-1.5),SIMD3(1.5,0,-1.5),SIMD3(1.5,0,1.5),SIMD3(-1.5,0,1.5))
        let map=KleptonRoomMeshMap(floors:floor,obstacles:[],head:SIMD3(0,1.6,0))!
        // Moving parallel to a straight edge must not modulate its warning
        // merely because the head passes through different grid cell centres.
        for x:Float in [0.9,1.05,1.15,1.25] {
            var minimum=Float.infinity,maximum = -Float.infinity
            for i in 0...600 {
                let z=Float(i)*0.001-0.3
                let d=map.floorClearance(at:SIMD3(x,1.6,z),radius:0.14)
                minimum=min(minimum,d);maximum=max(maximum,d)
                check(d<=1.5-x-0.14+0.00001,"never expands the observed floor")
            }
            check(maximum-minimum<0.00002,"parallel motion keeps exact edge distance at x=\(x); variation=\(maximum-minimum)")
        }
        // A distance function cannot jump by more than the query moved. The
        // old cell-centre bound has a discontinuity across these internal seams.
        var worstJump:Float=0
        for i in 2..<(map.width-2) {
            let x=map.origin.x+Float(i)*map.cellSize
            let a=map.floorClearance(at:SIMD3(x-0.0001,1.6,0.31),radius:0.14)
            let b=map.floorClearance(at:SIMD3(x+0.0001,1.6,0.31),radius:0.14)
            worstJump=max(worstJump,abs(a-b))
            check(abs(a-b)<=0.00022,"cell seam cannot create a clearance jump")
        }
        let table=quad(SIMD3(0.5,0.75,-0.6),SIMD3(1.2,0.75,-0.6),SIMD3(1.2,0.75,0.6),SIMD3(0.5,0.75,0.6))
        let furnished=KleptonRoomMeshMap(floors:floor,obstacles:table,head:SIMD3(-0.5,1.6,0))!
        var furnitureMinimum=Float.infinity,furnitureMaximum = -Float.infinity
        for i in 0...400 {
            let d=furnished.floorClearance(at:SIMD3(0.1,1.6,Float(i)*0.001-0.2),radius:0.14)
            furnitureMinimum=min(furnitureMinimum,d);furnitureMaximum=max(furnitureMaximum,d)
            check(d<=0.5-0.1-0.14+0.00001,"furniture footprint never shrinks beyond its observed edge")
        }
        check(furnitureMaximum-furnitureMinimum<0.00002,"moving beside furniture keeps its clearance stable")
        check(furnished.floorClearance(at:SIMD3(0.8,1.6,0),radius:0.14)<0,"standing in the furniture footprint remains blocked")
        print("furniture parallel clearance range: \(furnitureMinimum)...\(furnitureMaximum) m")
        #if FLOOR_BOUNDARY_ORACLE
        // Independent brute-force oracle: minimum distance to every closed
        // blocked cell rectangle (including a one-cell outside border). It
        // does not use boundary segments, merging, tree bounds or tree order.
        var rng:UInt64=0x139a
        func random()->Float {rng=rng&*6364136223846793005&+1;return Float((rng>>40)&0xffffff)/Float(0x1000000)}
        for trial in 0..<40 {
            let w=9,h=8
            var cells=(0..<(w*h)).map{_ in random()>0.3};cells[w+1]=true
            let boundary=KleptonRoomFloorBoundary(reachable:cells,width:w,depth:h)!
            for _ in 0..<200 {
                let p=SIMD2(random()*Float(w),random()*Float(h))
                guard cells[Int(p.y)*w+Int(p.x)] else{continue}
                var reference=Float.infinity
                for z in -1...h {for x in -1...w {
                    if x>=0 && x<w && z>=0 && z<h && cells[z*w+x] {continue}
                    let gap=simd_max(.zero,simd_max(SIMD2(Float(x),Float(z))-p,p-SIMD2(Float(x+1),Float(z+1))))
                    reference=min(reference,simd_length(gap))
                }}
                check(abs(boundary.signedDistance(at:p)-reference)<0.00001,"boundary agrees with blocked-cell oracle \(trial)")
            }
        }
        let island=KleptonRoomFloorBoundary(reachable:[true,false,false,false],width:2,depth:2)!
        check(island.signedDistance(at:SIMD2(1.5,1.5))<0,"unknown cells have negative distance")
        check(island.signedDistance(at:SIMD2(-1,0.5))<0,"outside is unknown")
        check(island.signedDistance(at:SIMD2(.nan,0)) == -.infinity,"invalid input fails closed")
        // Dense mask stresses boundary indexing rather than the unrelated 3D
        // triangle index. Record timing; avoid hardware-dependent pass limits.
        let w=256,h=256
        let dense=(0..<(w*h)).map{i in i%w%3 != 1 || i/w%3 != 1}
        let start=Date.timeIntervalSinceReferenceDate
        let denseBoundary=KleptonRoomFloorBoundary(reachable:dense,width:w,depth:h)!
        let built=Date.timeIntervalSinceReferenceDate
        var checksum:Float=0
        for _ in 0..<10000 {checksum+=denseBoundary.signedDistance(at:SIMD2(random()*Float(w),random()*Float(h)))}
        let end=Date.timeIntervalSinceReferenceDate
        check(checksum.isFinite,"dense queries remain finite")
        print("dense 256x256 mask: build \((built-start)*1000) ms, 10k queries \((end-built)*1000) ms on Mac")
        #endif
        print("\(checks) floor-distance checks; \(failures) failures; worst 0.2 mm seam step \(worstJump*1000) mm. Host geometry only.")
        if failures>0 {exit(1)}
    }
}
