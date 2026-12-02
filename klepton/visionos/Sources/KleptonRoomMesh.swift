import Foundation
import simd

// Begin before reading head/room coordinates. Reading the generation only
// after those inputs can mislabel an old pose as belonging to a new origin.
struct KleptonRoomScanCapture {
    let generation:UInt64
    init(context:()->UInt64){generation=context()}
    func readGeometry<T>(context:()->UInt64,_ read:()->T)->T? {
        guard context()==generation else{return nil}
        let value=read()
        guard context()==generation else{return nil}
        return value
    }
}

// Mesh updates alone do not describe a change in the player's seed location.
// A previously rejected scan must retry when the head moves into known clear
// floor, even if ARKit emits no new geometry while the room is stationary.
struct KleptonRoomScanPosition {
    private var builtHead:SIMD3<Float>?
    func needsRefresh(_ head:SIMD3<Float>)->Bool {
        guard [head.x,head.y,head.z].allSatisfy({$0.isFinite}) else{return false}
        guard let builtHead else{return true}
        return simd_distance(SIMD2(head.x,head.z),SIMD2(builtHead.x,builtHead.z))>=0.2 || abs(head.y-builtHead.y)>=0.2
    }
    mutating func began(at head:SIMD3<Float>) {builtHead=head}
}

// All views of one presented head sample share its velocity. Rendering a
// second eye or capture drawable must not feed a duplicate into the filter.
struct KleptonRoomHeadMotion {
    private var previous:(position:SIMD3<Float>,time:Double,context:UInt64)?
    private var velocity=SIMD3<Float>.zero
    mutating func reset(){self = .init()}
    mutating func update(position:SIMD3<Float>,at time:Double,context:UInt64)->SIMD3<Float> {
        guard time.isFinite,[position.x,position.y,position.z].allSatisfy({$0.isFinite}) else{reset();return .zero}
        if let previous,previous.context==context,previous.time==time,previous.position==position {return velocity}
        // A changed pose at the same timestamp is a correction, not a second
        // view of the same sample. Seed it below with zero velocity so the
        // correction cannot become predicted physical motion on the next frame.
        let old=previous;previous=(position,time,context)
        guard let old,old.context==context,time>old.time,time-old.time<=0.15 else{velocity = .zero;return .zero}
        let dt=Float(time-old.time),raw=(position-old.position)/dt
        guard simd_length(raw).isFinite,simd_length(raw)<=8 else{velocity = .zero;return .zero}
        velocity+=(raw-velocity)*(1-exp(-dt/0.02));return velocity
    }
}

// Predict only from distinct observations in the same physical frame. A
// repeated timestamp is reusable only when the joint positions also match;
// corrected/missing joints must not retain forecasts of their former pose.
struct KleptonRoomHandMotion {
    private var previous:(time:Double,points:[SIMD3<Float>?],predicted:[SIMD3<Float>],context:UInt64)?
    mutating func reset(){previous=nil}
    mutating func update(points:[SIMD3<Float>?],at time:Double,context:UInt64)->[SIMD3<Float>] {
        var predicted=[SIMD3<Float>]()
        if let old=previous,old.context==context,time==old.time,points==old.points {predicted=old.predicted}
        if let old=previous,old.context==context,time>old.time,time-old.time<=0.1 {
            let dt=Float(time-old.time)
            for i in 0..<min(3,min(points.count,old.points.count)) {
                if let p=points[i],let before=old.points[i] {
                    let velocity=(p-before)/dt,speed=simd_length(velocity)
                    if speed.isFinite,speed<=6 {
                        predicted.append(p+velocity*min(0.12,0.25/max(0.001,speed)))
                    }
                }
            }
        }
        previous=(time,points,predicted,context)
        return predicted
    }
}

// Immutable geometry in physical tracking coordinates. Game locomotion never
// enters this map. ARKit's classified mesh is the source, not a guessed square.
struct KleptonRoomTriangle:Sendable {
    let a:SIMD3<Float>,b:SIMD3<Float>,c:SIMD3<Float>
    init?(_ a:SIMD3<Float>,_ b:SIMD3<Float>,_ c:SIMD3<Float>) {
        guard [a,b,c].allSatisfy({p in p.x.isFinite && p.y.isFinite && p.z.isFinite && simd_length(p)<10000}),
              simd_length_squared(simd_cross(b-a,c-a))>1e-10 else{return nil}
        self.a=a;self.b=b;self.c=c
    }
    var lower:SIMD3<Float> {simd_min(a,simd_min(b,c))}
    var upper:SIMD3<Float> {simd_max(a,simd_max(b,c))}
    private func segment(_ p:SIMD3<Float>,_ x:SIMD3<Float>,_ y:SIMD3<Float>)->SIMD3<Float> {
        let d=y-x,l=simd_length_squared(d)
        return l>1e-10 ? x+d*min(1,max(0,simd_dot(p-x,d)/l)):x
    }
    func closest(to p:SIMD3<Float>)->SIMD3<Float> {
        let n=simd_cross(b-a,c-a),q=p-n*(simd_dot(p-a,n)/simd_length_squared(n))
        if simd_dot(simd_cross(b-a,q-a),n)>=0 && simd_dot(simd_cross(c-b,q-b),n)>=0 && simd_dot(simd_cross(a-c,q-c),n)>=0 {return q}
        return [segment(p,a,b),segment(p,b,c),segment(p,c,a)].min{simd_distance_squared($0,p)<simd_distance_squared($1,p)}!
    }
    func floorHeight(at p:SIMD2<Float>)->Float? {
        let av=SIMD2(a.x,a.z),u=SIMD2(b.x,b.z)-av,v=SIMD2(c.x,c.z)-av,w=p-av
        let det=u.x*v.y-u.y*v.x
        guard abs(det)>1e-8 else{return nil}
        let s=(w.x*v.y-w.y*v.x)/det,t=(u.x*w.y-u.y*w.x)/det
        guard s >= -0.0001,t >= -0.0001,s+t<=1.0001 else{return nil}
        return a.y+s*(b.y-a.y)+t*(c.y-a.y)
    }
    func projectedDistanceSquared(_ p:SIMD2<Float>)->Float {
        if floorHeight(at:p) != nil {return 0}
        let vertices=[SIMD2(a.x,a.z),SIMD2(b.x,b.z),SIMD2(c.x,c.z)]
        return (0..<3).map {i -> Float in
            let start=vertices[i],d=vertices[(i+1)%3]-start,l=simd_length_squared(d)
            let q=l>1e-10 ? start+d*min(1,max(0,simd_dot(p-start,d)/l)):start
            return simd_distance_squared(q,p)
        }.min()!
    }
}

// A cell is observed only when the UNION of floor faces covers its entire
// footprint. Center samples miss sub-cell gaps; requiring one face to cover
// every corner would instead turn ordinary mesh diagonals into false walls.
private enum KleptonRoomFloorCoverage {
    typealias Polygon = [SIMD2<Double>]
    static let cell: Polygon = [SIMD2(0,0),SIMD2(1,0),SIMD2(1,1),SIMD2(0,1)]

    static func area(_ polygon: Polygon) -> Double {
        guard polygon.count >= 3 else { return 0 }
        let origin = polygon[0]
        var twice = 0.0
        for i in 1..<(polygon.count-1) {
            let a = polygon[i]-origin, b = polygon[i+1]-origin
            twice += a.x*b.y-a.y*b.x
        }
        return twice/2
    }

    static func clip(_ polygon: Polygon, from a: SIMD2<Double>, to b: SIMD2<Double>, inside: Bool) -> Polygon {
        guard let last = polygon.last else { return [] }
        let edge = b-a
        func distance(_ p: SIMD2<Double>) -> Double {
            let q = p-a
            return (edge.x*q.y-edge.y*q.x)*(inside ? 1 : -1)
        }
        // Most faces/cell fragments lie wholly on one side. Retain their
        // existing storage instead of allocating a new polygon per edge.
        var minimum = Double.infinity, maximum = -Double.infinity
        for point in polygon {
            let d = distance(point); minimum = min(minimum,d); maximum = max(maximum,d)
        }
        if minimum >= 0 { return polygon }
        if maximum < 0 { return [] }
        var output = Polygon(), previous = last, previousDistance = distance(last)
        output.reserveCapacity(polygon.count+1)
        func append(_ point: SIMD2<Double>) {
            if output.last != point { output.append(point) }
        }
        for point in polygon {
            let d = distance(point)
            if (d >= 0) != (previousDistance >= 0) {
                append(previous+(point-previous)*(previousDistance/(previousDistance-d)))
            }
            if d >= 0 { append(point) }
            previous = point; previousDistance = d
        }
        if output.count > 1, output.first == output.last { output.removeLast() }
        return output
    }

    static func projection(_ triangle: KleptonRoomTriangle, level: Float) -> Polygon {
        // Clip against the existing accepted floor-height band as well: a
        // sloped face's center alone cannot certify the rest of its footprint.
        var vertices = [triangle.a,triangle.b,triangle.c].map { SIMD3<Double>($0) }
        for (height, sign) in [(Double(level)-0.12,1.0),(Double(level)+0.12,-1.0)] {
            guard let last = vertices.last else { return [] }
            var output = [SIMD3<Double>](), previous = last, previousDistance = (last.y-height)*sign
            for point in vertices {
                let d = (point.y-height)*sign
                if (d >= 0) != (previousDistance >= 0) {
                    output.append(previous+(point-previous)*(previousDistance/(previousDistance-d)))
                }
                if d >= 0 { output.append(point) }
                previous = point; previousDistance = d
            }
            vertices = output
        }
        let result = vertices.map { SIMD2($0.x,$0.z) }
        return area(result) < 0 ? Array(result.reversed()) : result
    }

    static func inCell(_ polygon: Polygon, origin: SIMD2<Double>, size: Double) -> Polygon {
        var result = polygon.map { ($0-origin)/size }
        for i in cell.indices {
            result = clip(result,from:cell[i],to:cell[(i+1)%cell.count],inside:true)
        }
        return result
    }

    static func subtract(_ covered: Polygon, from unknown: [Polygon]) -> [Polygon] {
        var result = [Polygon]()
        for polygon in unknown {
            let start = result.count
            var remainder = polygon
            for i in covered.indices {
                let a = covered[i], b = covered[(i+1)%covered.count]
                guard a != b else { continue }
                let outside = clip(remainder,from:a,to:b,inside:false)
                // Only roundoff-size, zero-area fragments are discarded.
                // Coordinates are normalized to one cell; there is no spatial
                // expansion that could bridge an unobserved strip.
                if abs(area(outside)) > 1e-12 { result.append(outside) }
                remainder = clip(remainder,from:a,to:b,inside:true)
                if abs(area(remainder)) <= 1e-12 {
                    // No positive-area intersection: this face removed
                    // nothing. Keep the original fragment instead of its
                    // artificial partition by unrelated extended edge lines.
                    result.removeLast(result.count-start)
                    result.append(polygon)
                    break
                }
            }
        }
        return result
    }
}

// Exact distance to the boundary of the already conservative floor-cell union.
// A centre-distance bound minus a cell diagonal and query offset is safe but
// jumps at internal seams. That can make a stationary nearby wall repeatedly
// reveal the room while the person moves parallel to it. Merged axis-aligned
// edges retain every blocked/unknown cell without that extra approximation.
struct KleptonRoomFloorBoundary:Sendable {
    private struct Edge:Sendable {var lower:SIMD2<Float>,upper:SIMD2<Float>}
    private struct Node:Sendable {
        var lower:SIMD2<Float>,upper:SIMD2<Float>,first:Int,count:Int,left:Int = -1,right:Int = -1
    }
    private let reachable:[Bool],width:Int,depth:Int
    private let edges:[Edge],nodes:[Node],order:[Int]
    init?(reachable:[Bool],width:Int,depth:Int) {
        guard width>0,depth>0,width<=256,depth<=256,reachable.count==width*depth else{return nil}
        self.reachable=reachable;self.width=width;self.depth=depth
        func free(_ x:Int,_ z:Int)->Bool {x>=0 && x<width && z>=0 && z<depth && reachable[z*width+x]}
        var edges=[Edge]()
        for z in 0...depth {
            if Task.isCancelled {return nil}
            var start:Int?
            for x in 0...width {
                let boundary=x<width && free(x,z-1) != free(x,z)
                if boundary {if start==nil {start=x}}
                else if let first=start {
                    edges.append(.init(lower:SIMD2(Float(first),Float(z)),upper:SIMD2(Float(x),Float(z))))
                    start=nil
                }
            }
        }
        for x in 0...width {
            if Task.isCancelled {return nil}
            var start:Int?
            for z in 0...depth {
                let boundary=z<depth && free(x-1,z) != free(x,z)
                if boundary {if start==nil {start=z}}
                else if let first=start {
                    edges.append(.init(lower:SIMD2(Float(x),Float(first)),upper:SIMD2(Float(x),Float(z))))
                    start=nil
                }
            }
        }
        guard !edges.isEmpty else{return nil}
        var order=Array(edges.indices),nodes=[Node]()
        func build(_ first:Int,_ end:Int)->Int? {
            guard !Task.isCancelled else{return nil}
            var lower=SIMD2<Float>(repeating:.infinity),upper = -lower
            for i in first..<end {lower=simd_min(lower,edges[order[i]].lower);upper=simd_max(upper,edges[order[i]].upper)}
            let index=nodes.count;nodes.append(.init(lower:lower,upper:upper,first:first,count:end-first))
            if end-first<=8 {return index}
            let axis=upper.x-lower.x>=upper.y-lower.y ? 0:1
            order[first..<end].sort {
                let a=edges[$0].lower[axis]+edges[$0].upper[axis],b=edges[$1].lower[axis]+edges[$1].upper[axis]
                return a==b ? $0<$1:a<b
            }
            let middle=(first+end)/2
            guard let left=build(first,middle),let right=build(middle,end) else{return nil}
            nodes[index].count=0;nodes[index].left=left;nodes[index].right=right
            return index
        }
        guard build(0,order.count) != nil else{return nil}
        self.edges=edges;self.order=order;self.nodes=nodes
    }
    // Coordinates and result are in cell units. Signed distance also keeps
    // holes and unreachable islands explicitly negative when radius is zero.
    func signedDistance(at p:SIMD2<Float>)->Float {
        guard p.x.isFinite,p.y.isFinite else{return -.infinity}
        func distanceSquared(_ lower:SIMD2<Float>,_ upper:SIMD2<Float>)->Float {
            simd_length_squared(simd_max(.zero,simd_max(lower-p,p-upper)))
        }
        var best=Float.infinity,stack=[0]
        stack.reserveCapacity(32)
        while let i=stack.popLast() {
            let n=nodes[i]
            guard distanceSquared(n.lower,n.upper)<best else{continue}
            if n.count>0 {
                for j in n.first..<(n.first+n.count) {
                    let edge=edges[order[j]];best=min(best,distanceSquared(edge.lower,edge.upper))
                }
            } else {
                let a=nodes[n.left],b=nodes[n.right]
                let da=distanceSquared(a.lower,a.upper),db=distanceSquared(b.lower,b.upper)
                if da<db {if db<best {stack.append(n.right)};if da<best {stack.append(n.left)}}
                else {if da<best {stack.append(n.left)};if db<best {stack.append(n.right)}}
            }
        }
        let inside=p.x>=0 && p.y>=0 && p.x<Float(width) && p.y<Float(depth)
            && reachable[Int(p.y)*width+Int(p.x)]
        return inside ? sqrt(best):-sqrt(best)
    }
}

struct KleptonRoomMeshMap:Sendable {
    private struct Cell:Hashable,Sendable {let x:Int,y:Int,z:Int}
    let floorHeight:Float,cellSize:Float,origin:SIMD2<Float>
    let width:Int,depth:Int
    let reachableCells:Int
    let nativeArea:KleptonRoomArea
    let previewPoints:[SIMD3<Float>]
    private let floorBoundary:KleptonRoomFloorBoundary
    private let surfaces:[KleptonRoomTriangle]
    private struct SurfaceNode:Sendable {
        var lower:SIMD3<Float>,upper:SIMD3<Float>
        var first:Int,count:Int,left:Int = -1,right:Int = -1
        func distanceSquared(to p:SIMD3<Float>)->Float {
            let gap=simd_max(.zero,simd_max(lower-p,p-upper));return simd_length_squared(gap)
        }
    }
    private let nodes:[SurfaceNode]
    private let surfaceOrder:[Int]

    init?(floors:[KleptonRoomTriangle],obstacles:[KleptonRoomTriangle],head:SIMD3<Float>,insideRoom:((SIMD3<Float>)->Bool)?=nil) {
        guard !Task.isCancelled,!floors.isEmpty,floors.count+obstacles.count<=200000,
              [head.x,head.y,head.z].allSatisfy({$0.isFinite}),simd_length(head)<10000 else{return nil}
        let levels=floors.compactMap{$0.floorHeight(at:SIMD2(head.x,head.z))}.filter{head.y-$0>0.25 && head.y-$0<3}
        guard let level=levels.max() else{return nil}
        floorHeight=level
        let lo=floors.reduce(SIMD3<Float>(repeating:.infinity)){simd_min($0,$1.lower)}
        let hi=floors.reduce(SIMD3<Float>(repeating:-.infinity)){simd_max($0,$1.upper)}
        let cell=max(0.075,max(hi.x-lo.x,hi.z-lo.z)/252)
        // Very large/invalid maps stay unknown rather than erasing small hazards.
        guard cell.isFinite,cell<=0.15 else{return nil}
        cellSize=cell
        let origin=SIMD2(lo.x-cell,lo.z-cell)
        let width=Int(ceil((hi.x-lo.x)/cell))+2,depth=Int(ceil((hi.z-lo.z)/cell))+2
        self.origin=origin;self.width=width;self.depth=depth
        guard width>=3,depth>=3,width<=256,depth<=256 else{return nil}
        var free=[Bool](repeating:false,count:width*depth)
        var unknown=[Int:[KleptonRoomFloorCoverage.Polygon]]()
        var fragmentLimited=[Bool](repeating:false,count:width*depth)
        func limits(_ t:KleptonRoomTriangle,_ pad:Float)->(Int,Int,Int,Int) {
            // Use the same precision as cell clipping; a rounded-up minimum
            // must not skip a thin portion of the preceding cell at a seam.
            (max(0,Int(floor((Double(t.lower.x)-Double(pad)-Double(origin.x))/Double(cell)))),
             min(width-1,Int(floor((Double(t.upper.x)+Double(pad)-Double(origin.x))/Double(cell)))),
             max(0,Int(floor((Double(t.lower.z)-Double(pad)-Double(origin.y))/Double(cell)))),
             min(depth-1,Int(floor((Double(t.upper.z)+Double(pad)-Double(origin.y))/Double(cell)))))
        }
        // Consider faces large enough to cover a cell before tiny refinements.
        // Otherwise redundant slivers can exhaust the fragment budget before
        // the already observed broad floor is visited. This changes only work
        // order, never the full-cell coverage test or the geometry retained.
        for broadPass in [true,false] {for triangle in floors {
            if Task.isCancelled {return nil}
            let u=triangle.b-triangle.a,v=triangle.c-triangle.a
            guard (abs(Double(u.x)*Double(v.z)-Double(u.z)*Double(v.x))*0.5>=Double(cell)*Double(cell))==broadPass else{continue}
            let polygon=KleptonRoomFloorCoverage.projection(triangle,level:level)
            guard polygon.count>=3 else{continue}
            let r=limits(triangle,0);guard r.0<=r.1,r.2<=r.3 else{continue}
            for z in r.2...r.3 {
                if Task.isCancelled {return nil}
                for x in r.0...r.1 where !free[z*width+x] {
                let i=z*width+x
                // A face smaller than a cell cannot independently prove it
                // complete after the cell's fragment budget was exhausted.
                if fragmentLimited[i] && !broadPass {continue}
                let start=SIMD2<Double>(origin)+SIMD2(Double(x),Double(z))*Double(cell)
                let covered=KleptonRoomFloorCoverage.inCell(polygon,origin:start,size:Double(cell))
                guard abs(KleptonRoomFloorCoverage.area(covered))>1e-12 else{continue}
                let remaining=KleptonRoomFloorCoverage.subtract(covered,from:unknown[i] ?? [KleptonRoomFloorCoverage.cell])
                // Keep this cell unknown when its exact coverage is too
                // fragmented. An unrelated hard-to-map patch must not erase
                // the room's already proven floor. Discard partial fragments,
                // never their gaps; only a later face covering the whole cell
                // can recover a limited cell without storing its union again.
                if remaining.count>128 {
                    fragmentLimited[i]=true;unknown.removeValue(forKey:i);continue
                }
                if remaining.isEmpty {free[i]=true;unknown.removeValue(forKey:i)}
                else if !fragmentLimited[i] {unknown[i]=remaining}
            }}
        }}
        let pad=cell*0.707107
        for triangle in obstacles where triangle.upper.y>level+0.08 && triangle.lower.y<head.y+0.15 {
            if Task.isCancelled {return nil}
            let r=limits(triangle,pad);guard r.0<=r.1,r.2<=r.3 else{continue}
            for z in r.2...r.3 {for x in r.0...r.1 where free[z*width+x] {
                let p=origin+SIMD2(Float(x)+0.5,Float(z)+0.5)*cell
                if triangle.projectedDistanceSquared(p)<=pad*pad {free[z*width+x]=false}
            }}
        }
        if let insideRoom {
            for z in 0..<depth {for x in 0..<width where free[z*width+x] {
                if Task.isCancelled {return nil}
                let p=origin+SIMD2(Float(x)+0.5,Float(z)+0.5)*cell
                free[z*width+x]=insideRoom(SIMD3(p.x,level+0.1,p.y)) && insideRoom(SIMD3(p.x,level+1,p.y))
            }}
        }
        let sx=Int(floor((head.x-origin.x)/cell)),sz=Int(floor((head.z-origin.y)/cell))
        guard sx>=0,sx<width,sz>=0,sz<depth,free[sz*width+sx] else{return nil}
        var seen=[Bool](repeating:false,count:free.count),queue=[sz*width+sx],cursor=0
        seen[queue[0]]=true
        while cursor<queue.count {
            let i=queue[cursor];cursor+=1;let x=i%width,z=i/width
            for (nx,nz) in [(x-1,z),(x+1,z),(x,z-1),(x,z+1)] where nx>=0 && nx<width && nz>=0 && nz<depth {
                let n=nz*width+nx
                if free[n] && !seen[n] {seen[n]=true;queue.append(n)}
            }
        }
        reachableCells=queue.count
        var field=seen.map{$0 ? Float(1e9):0}
        for z in 0..<depth {
            let row=Self.squaredDistance(Array(field[(z*width)..<((z+1)*width)]))
            field.replaceSubrange((z*width)..<((z+1)*width),with:row)
        }
        for x in 0..<width {
            let column=Self.squaredDistance((0..<depth).map{field[$0*width+x]})
            for z in 0..<depth {field[z*width+x]=sqrt(column[z])*cell}
        }
        guard let floorBoundary=KleptonRoomFloorBoundary(reachable:seen,width:width,depth:depth) else{return nil}
        self.floorBoundary=floorBoundary
        // OpenVR exposes a rectangle, not a room mesh. Export an observed,
        // clear inscribed square for compatibility; actual warnings use the
        // complete room field and surfaces, never this rectangle as a limit.
        var square=[Int](repeating:0,count:field.count),best=(size:0,x:0,z:0)
        for z in 1..<depth {for x in 1..<width where field[z*width+x]>0.14+cell*0.707107 {
            let i=z*width+x,s=1+min(square[i-1],square[i-width],square[i-width-1]);square[i]=s
            if s>best.size {best=(s,x,z)}
        }}
        let side=min(5,Float(best.size)*cell-cell)
        guard side>=0.5 else{return nil}
        let left=origin.x+Float(best.x+1-best.size)*cell+cell/2
        let back=origin.y+Float(best.z+1-best.size)*cell+cell/2
        let right=origin.x+Float(best.x+1)*cell-cell/2,front=origin.y+Float(best.z+1)*cell-cell/2
        var matrix=matrix_identity_float4x4
        matrix[3]=SIMD4(min(right-side/2,max(left+side/2,head.x)),level,min(front-side/2,max(back+side/2,head.z)),1)
        guard let area=KleptonRoomArea(worldFromArea:matrix,sideLength:side) else{return nil};nativeArea=area
        surfaces=obstacles+floors
        // Exact nearest-surface BVH. Dense reconstruction must not turn each
        // per-frame query into a hash set of thousands of nearby triangles.
        // Geometry is retained in full; only noncompetitive bounds are pruned.
        let geometry=surfaces
        let lower=geometry.map{$0.lower},upper=geometry.map{$0.upper}
        let centres=zip(lower,upper).map{($0+$1)*0.5}
        var order=Array(geometry.indices),tree=[SurfaceNode]()
        tree.reserveCapacity(geometry.count/4+1)
        func build(_ first:Int,_ end:Int)->Int? {
            guard !Task.isCancelled else{return nil}
            var lo=SIMD3<Float>(repeating:.infinity),hi=SIMD3<Float>(repeating:-.infinity)
            var centreLo=lo,centreHi=hi
            for n in first..<end {
                let i=order[n];lo=simd_min(lo,lower[i]);hi=simd_max(hi,upper[i])
                centreLo=simd_min(centreLo,centres[i]);centreHi=simd_max(centreHi,centres[i])
            }
            let node=tree.count;tree.append(.init(lower:lo,upper:hi,first:first,count:end-first))
            if end-first<=8 {return node}
            let span=centreHi-centreLo
            let axis=span.x>=span.y && span.x>=span.z ? 0:span.y>=span.z ? 1:2
            order[first..<end].sort {
                centres[$0][axis]==centres[$1][axis] ? $0<$1:centres[$0][axis]<centres[$1][axis]
            }
            let middle=(first+end)/2
            guard let left=build(first,middle),let right=build(middle,end) else{return nil}
            tree[node].count=0;tree[node].left=left;tree[node].right=right;return node
        }
        guard !geometry.isEmpty,build(0,geometry.count) != nil else{return nil}
        nodes=tree;surfaceOrder=order
        var visual=[Cell:SIMD3<Float>]()
        for t in obstacles {for p in [t.a,t.b,t.c] {
            visual[Cell(x:Int(floor(p.x/0.15)),y:Int(floor(p.y/0.15)),z:Int(floor(p.z/0.15)))]=p
        }}
        for z in 1..<(depth-1) {for x in 1..<(width-1) where seen[z*width+x] {
            if !seen[z*width+x-1] || !seen[z*width+x+1] || !seen[(z-1)*width+x] || !seen[(z+1)*width+x] {
                let p=origin+SIMD2(Float(x)+0.5,Float(z)+0.5)*cell
                visual[Cell(x:x,y:Int.min,z:z)]=SIMD3(p.x,level+0.04,p.y)
            }
        }}
        let ordered=visual.sorted {a,b in a.key.x==b.key.x ? (a.key.y==b.key.y ? a.key.z<b.key.z:a.key.y<b.key.y):a.key.x<b.key.x}.map{$0.value}
        let step=max(1,Int(ceil(Double(ordered.count)/3000)))
        previewPoints=stride(from:0,to:ordered.count,by:step).map{ordered[$0]}
    }
    // Exact separable Euclidean distance transform over the sampled floor mask.
    private static func squaredDistance(_ input:[Float])->[Float] {
        let n=input.count
        var v=[Int](repeating:0,count:n),z=[Float](repeating:0,count:n+1),d=[Float](repeating:0,count:n),k=0
        z[0] = -.infinity;z[1] = .infinity
        for q in 1..<n {
            func crossing(_ p:Int)->Float {(input[q]+Float(q*q)-input[p]-Float(p*p))/Float(2*(q-p))}
            var s=crossing(v[k])
            while k>0 && s<=z[k] {k-=1;s=crossing(v[k])}
            k+=1;v[k]=q;z[k]=s;z[k+1] = .infinity
        }
        k=0
        for q in 0..<n {while z[k+1]<Float(q) {k+=1};let delta=q-v[k];d[q]=Float(delta*delta)+input[v[k]]}
        return d
    }
    func floorClearance(at p:SIMD3<Float>,radius:Float)->Float {
        guard [p.x,p.y,p.z,radius].allSatisfy({$0.isFinite}),simd_length(p)<10000,radius>=0 else{return -.infinity}
        let local=(SIMD2(p.x,p.z)-origin)/cellSize
        return floorBoundary.signedDistance(at:local)*cellSize-radius
    }
    func nearestSurface(to p:SIMD3<Float>,within radius:Float)->(point:SIMD3<Float>,distance:Float)? {
        guard [p.x,p.y,p.z,radius].allSatisfy({$0.isFinite}),simd_length(p)<10000,radius>0,radius<=2 else{return nil}
        var bestSquared=radius*radius,result:SIMD3<Float>?
        var stack=[0]
        stack.reserveCapacity(32)
        while let index=stack.popLast() {
            let node=nodes[index]
            guard node.distanceSquared(to:p)<bestSquared else{continue}
            if node.count>0 {
                for offset in node.first..<(node.first+node.count) {
                    let triangle=surfaces[surfaceOrder[offset]],gap=simd_max(.zero,simd_max(triangle.lower-p,p-triangle.upper))
                    guard simd_length_squared(gap)<bestSquared else{continue}
                    let q=triangle.closest(to:p),d=simd_distance_squared(p,q)
                    if d<bestSquared {bestSquared=d;result=q}
                }
            } else {
                let a=nodes[node.left].distanceSquared(to:p),b=nodes[node.right].distanceSquared(to:p)
                // Visit the nearer child first so its exact hit tightens the
                // bound before the farther subtree is considered.
                if a<b {
                    if b<bestSquared {stack.append(node.right)}
                    if a<bestSquared {stack.append(node.left)}
                } else {
                    if a<bestSquared {stack.append(node.left)}
                    if b<bestSquared {stack.append(node.right)}
                }
            }
        }
        return result.map{($0,sqrt(bestSquared))}
    }
}

struct KleptonRoomProximity {
    var headWarning:Float,handWarning:Float,gameOpacity:Float
    static func evaluate(map:KleptonRoomMeshMap?,head:SIMD3<Float>,velocity:SIMD3<Float>,hands:[SIMD3<Float>])->Self {
        guard let map,[head.x,head.y,head.z,velocity.x,velocity.y,velocity.z].allSatisfy({$0.isFinite}) else {
            return .init(headWarning:0,handWarning:0,gameOpacity:0)
        }
        let speed=simd_length(velocity),v=speed>1.5 ? velocity*(1.5/speed):velocity
        let ahead=head+v*0.25
        var h=min(map.floorClearance(at:head,radius:0.14),map.floorClearance(at:ahead,radius:0.14))
        for p in [head,ahead] {if let hit=map.nearestSurface(to:p,within:0.7) {h=min(h,hit.distance-0.14)}}
        let hand=hands.compactMap{map.nearestSurface(to:$0,within:0.5).map{$0.distance-0.06}}.min() ?? .infinity
        func smooth(_ x:Float)->Float {let t=min(1,max(0,x));return t*t*(3-2*t)}
        let headWarning=0.28*(1-smooth(h/0.45)),handWarning=0.22*(1-smooth(hand/0.25))
        return .init(headWarning:headWarning,handWarning:handWarning,gameOpacity:min(smooth(h/0.24),0.3+0.7*smooth(hand/0.08)))
    }
}

struct KleptonRoomOpacity {
    private var value:Float=0
    private var previous:Double?
    private var context:UInt64?
    mutating func update(_ target:Float,at now:Double,context:UInt64)->Float {
        guard target.isFinite,now.isFinite else{self = .init();return 0}
        let target=min(1,max(0,target))
        guard let old=previous,now>=old,now-old<=0.2 else {
            previous=now;self.context=context;value=0;return 0
        }
        let dt=Float(now-old);previous=now
        if self.context != context {self.context=context;value=min(value,target)}
        if target<value {value=target} // Reveal real space immediately when needed.
        else {value+=(target-value)*(1-exp(-dt/0.3))}
        return value
    }
}
