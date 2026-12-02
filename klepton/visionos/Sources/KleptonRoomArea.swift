import Foundation
import simd

// Physical room geometry only. Never add game locomotion to these transforms.
struct KleptonRoomArea:Sendable {
    static let side: Float = 1.524 // Exactly five feet.
    static let warningMargin: Float = 0.25
    let worldFromArea: simd_float4x4
    let sideLength:Float

    static func rigid(_ m: simd_float4x4) -> Bool {
        for i in 0..<4 { for j in 0..<4 where !m[i][j].isFinite { return false } }
        let x=SIMD3(m[0].x,m[0].y,m[0].z),y=SIMD3(m[1].x,m[1].y,m[1].z),z=SIMD3(m[2].x,m[2].y,m[2].z)
        return abs(simd_length(x)-1)<0.005 && abs(simd_length(y)-1)<0.005 && abs(simd_length(z)-1)<0.005
            && abs(simd_dot(x,y))<0.005 && abs(simd_dot(x,z))<0.005 && abs(simd_dot(y,z))<0.005
            && simd_dot(simd_cross(x,y),z)>0.99 && abs(m[0].w)+abs(m[1].w)+abs(m[2].w)<0.001
            && abs(m[3].w-1)<0.001 && simd_length(SIMD3(m[3].x,m[3].y,m[3].z))<10000
    }

    init?(worldFromArea: simd_float4x4,sideLength:Float=Self.side) {
        guard Self.rigid(worldFromArea), worldFromArea[1].y>0.98,sideLength.isFinite,sideLength>=0.5,sideLength<=5 else { return nil }
        self.worldFromArea=worldFromArea;self.sideLength=sideLength
    }

    var corners: [SIMD3<Float>] {
        let h=sideLength/2
        return [SIMD4<Float>(-h,0,-h,1),SIMD4(h,0,-h,1),SIMD4(h,0,h,1),SIMD4(-h,0,h,1)].map {
            let p=worldFromArea * $0;return SIMD3(p.x,p.y,p.z)
        }
    }

    // Positive inside, zero on an edge, negative outside. Corners count too.
    func clearance(at point: SIMD3<Float>) -> Float? {
        guard point.x.isFinite,point.y.isFinite,point.z.isFinite else { return nil }
        let p=worldFromArea.inverse * SIMD4(point,1)
        return sideLength/2-max(abs(p.x),abs(p.z))
    }

    func warningOpacity(at point: SIMD3<Float>) -> Float? {
        clearance(at:point).map { min(0.9,max(0,(Self.warningMargin-$0)/Self.warningMargin)*0.9) }
    }

    // Preview uses a detected floor's height and normal. A detected patch is
    // not the room's usable footprint; the person must review the whole square.
    enum PreviewFailure:String,Error {case invalidHead,invalidFloor,notHorizontal,headHeight,heading}

    // visionOS PlaneAnchor extent coordinates describe an XY plane (normal Z),
    // matching RealityKit generatePlane(width:height:), not width:depth:.
    // Convert only classified floors into our canonical XZ play-area frame.
    // Apple engineer example: developer.apple.com/forums/thread/780999
    static func detectedFloorPreview(head:simd_float4x4,worldFromExtent:simd_float4x4)->Result<Self,PreviewFailure> {
        guard rigid(worldFromExtent) else{return .failure(.invalidFloor)}
        let sign:Float=worldFromExtent[2].y>=0 ? 1:-1
        guard abs(worldFromExtent[2].y)>0.98 else{return .failure(.notHorizontal)}
        let floor=simd_float4x4(worldFromExtent[0],worldFromExtent[2]*sign,
                              -worldFromExtent[1]*sign,worldFromExtent[3])
        return evaluateFloorPreview(head:head,floor:floor)
    }

    static func floorPreview(head:simd_float4x4,floor:simd_float4x4)->Self? {
        try? evaluateFloorPreview(head:head,floor:floor).get()
    }
    static func evaluateFloorPreview(head:simd_float4x4,floor:simd_float4x4)->Result<Self,PreviewFailure> {
        guard rigid(head) else{return .failure(.invalidHead)}
        guard rigid(floor) else{return .failure(.invalidFloor)}
        guard floor[1].y>0.98 else{return .failure(.notHorizontal)}
        let h=head[3],p=floor[3],n=floor[1]
        let y=p.y-(n.x*(h.x-p.x)+n.z*(h.z-p.z))/n.y
        guard h.y-y>0.25,h.y-y<3 else { return .failure(.headHeight) }
        let up=SIMD3(n.x,n.y,n.z),back=SIMD3(head[2].x,head[2].y,head[2].z)
        var flat=back-up*simd_dot(up,back)
        // Looking at the floor must not hide the floor preview. At near-vertical
        // pitch use the headset's horizontal right axis to resolve its heading.
        if simd_length(flat)<=0.2 {
            let right=SIMD3(head[0].x,head[0].y,head[0].z)
            flat=simd_cross(right-up*simd_dot(up,right),up)
        }
        guard simd_length(flat)>0.2 else { return .failure(.heading) }
        let z=simd_normalize(flat),x=simd_cross(up,z)
        let m=simd_float4x4(SIMD4(x,0),SIMD4(up,0),SIMD4(z,0),SIMD4(h.x,y,h.z,1))
        guard let area=Self(worldFromArea:m) else{return .failure(.invalidFloor)}
        return .success(area)
    }

    // Retained for callers that explicitly require complete detected coverage.
    static func placement(head:simd_float4x4, floor:simd_float4x4,
                          extent:SIMD2<Float>) -> Self? {
        guard extent.x.isFinite,extent.y.isFinite,extent.x>=side,extent.y>=side,
              let area=floorPreview(head:head,floor:floor) else{return nil}
        let inv=floor.inverse
        for corner in area.corners {
            let q=inv * SIMD4(corner,1)
            if abs(q.x)>extent.x/2-0.01 || abs(q.z)>extent.y/2-0.01 { return nil }
        }
        return area
    }
}

// Once placed, head motion no longer drags or rotates the preview. Keep its
// transform relative to the actual floor anchor so ARKit rebases move both.
struct KleptonRoomPlacementDraft {
    private(set) var floorID:UUID?
    private var floorFromArea:simd_float4x4?
    var locked:Bool {floorFromArea != nil}
    mutating func reset(){self = .init()}
    mutating func place(_ area:KleptonRoomArea,on id:UUID,worldFromFloor:simd_float4x4)->Bool {
        guard KleptonRoomArea.rigid(worldFromFloor) else{return false}
        floorID=id;floorFromArea=worldFromFloor.inverse*area.worldFromArea;return true
    }
    func area(on id:UUID,worldFromFloor:simd_float4x4)->KleptonRoomArea? {
        guard floorID==id,let floorFromArea,KleptonRoomArea.rigid(worldFromFloor) else{return nil}
        return KleptonRoomArea(worldFromArea:worldFromFloor*floorFromArea)
    }
}

struct KleptonRoomPlacementStability {
    private var first: (area: KleptonRoomArea,time:Double)?
    private var previousTime: Double?
    private var samples=0
    mutating func update(_ area:KleptonRoomArea?,at time:Double) -> Bool {
        guard time.isFinite,let area else { self = .init();return false }
        if let previousTime,time<=previousTime || time-previousTime>0.15 { self = .init() }
        previousTime=time
        if let f=first {
            let d=area.worldFromArea[3]-f.area.worldFromArea[3]
            let a=simd_quatf(area.worldFromArea),b=simd_quatf(f.area.worldFromArea)
            let angle=2*acos(min(1,abs(simd_dot(a.vector,b.vector))))
            if simd_length(d)>0.02 || angle>0.04 { first=nil;samples=0 }
        }
        if first == nil { first=(area,time) }
        samples += 1
        return samples>=6 && time-first!.time>=0.5
    }
}
