import Foundation
import simd

enum KleptonHandTravel {
    static var automaticRoomEnabled:Bool {
        #if KL_ALYX_LAUNCHER && KL_HANDS_ONLY
        return ProcessInfo.processInfo.environment["KL_ROOM_LEGACY"] != "1"
        #else
        return false
        #endif
    }
    private final class Choice: @unchecked Sendable {
        let lock=NSLock()
        var room=true
    }
    private static let choice=Choice()
    static var roomModeEnabled:Bool {choice.lock.lock();defer{choice.lock.unlock()};return choice.room}
    static func setRoomMode(_ enabled:Bool){choice.lock.lock();choice.room=enabled;choice.lock.unlock()}
    static let preferenceKey="handPointTeleport"
    static var enabled:Bool {
        if let value=ProcessInfo.processInfo.environment["KL_HAND_POINT_TELEPORT"] {
            return !["","0","no","off","false"].contains(value.lowercased())
        }
        return UserDefaults.standard.object(forKey:preferenceKey) as? Bool ?? true
    }
}

// The physical boundary never follows in-game travel. Automatic mode uses
// observed surfaces; legacy mode uses the saved square. Unknown space reveals
// passthrough and does not authorize movement.
struct KleptonRoomGuard {
    var opacity:Float
    var urgent:Bool
    var gameOpacity:Float
    var allowsTeleport:Bool
    // Front, right, back, left in the saved square's coordinates.
    var wallOpacity=SIMD4<Float>.zero
    var wallUrgent=SIMD4<Float>.zero
    static func evaluate(mesh:KleptonRoomMeshMap?,head:SIMD3<Float>?,velocity:SIMD3<Float> = .zero,hands:[SIMD3<Float>]=[])->Self {
        guard let mesh,let head else{return .init(opacity:0,urgent:true,gameOpacity:0,allowsTeleport:false)}
        let proximity=KleptonRoomProximity.evaluate(map:mesh,head:head,velocity:velocity,hands:hands)
        let clearance=min(mesh.floorClearance(at:head,radius:0.14),
            (mesh.nearestSurface(to:head,within:0.7)?.distance ?? 10)-0.14)
        return .init(opacity:max(proximity.headWarning,proximity.handWarning),urgent:clearance<0.08,
                     gameOpacity:proximity.gameOpacity,allowsTeleport:clearance>0.08 && proximity.gameOpacity>0)
    }
    static func evaluate(area:KleptonRoomArea?,head:SIMD3<Float>?,hands:[SIMD3<Float>]=[])->Self {
        guard let area,let head,let distance=area.clearance(at:head) else {
            return .init(opacity:0,urgent:true,gameOpacity:0,allowsTeleport:false)
        }
        let bodyClearance=distance-0.12
        let handClearance=hands.compactMap{area.clearance(at:$0).map{$0-0.06}}.min() ?? .infinity
        let closest=min(bodyClearance,handClearance)
        let headEdges=area.edgeClearances(at:head)!-SIMD4<Float>(repeating:0.12)
        let handEdges=hands.compactMap{area.edgeClearances(at:$0).map{$0-SIMD4<Float>(repeating:0.06)}}
        var walls=SIMD4<Float>.zero,urgent=SIMD4<Float>.zero
        for i in 0..<4 {
            let hand=handEdges.map{$0[i]}.min() ?? .infinity
            // Reaching gets a shorter warning range than moving the head.
            walls[i]=min(0.95,max(0,max((0.35-headEdges[i])/0.35,(0.2-hand)/0.2))*0.95)
            urgent[i]=min(headEdges[i],hand)<0.08 ? 1:0
        }
        // Begin revealing the room before the head reaches the physical edge.
        let visible=min(1,max(0,bodyClearance/0.18))
        return .init(opacity:max(walls.x,walls.y,walls.z,walls.w),urgent:closest<0.08,gameOpacity:visible,
                     allowsTeleport:bodyClearance>0.08,wallOpacity:walls,wallUrgent:urgent)
    }
}

extension KleptonRoomArea {
    func edgeClearances(at point:SIMD3<Float>)->SIMD4<Float>? {
        guard point.x.isFinite,point.y.isFinite,point.z.isFinite else{return nil}
        let p=worldFromArea.inverse*SIMD4(point,1),h=sideLength/2
        return SIMD4(h+p.z,h-p.x,h-p.z,h+p.x)
    }
    // RoomAnchor.contains accepts world positions, as in Apple's room sample.
    // Sample the square throughout, not only its corners in a concave room.
    func fitsRoom(_ contains:(SIMD3<Float>)->Bool)->Bool {
        for y:Float in [0.1,1.2] {for x in 0...6 {for z in 0...6 {
            let p=worldFromArea*SIMD4((Float(x)/6-0.5)*sideLength,y,(Float(z)/6-0.5)*sideLength,1)
            if !contains(SIMD3(p.x,p.y,p.z)) {return false}
        }}}
        return true
    }
}

struct KleptonBoundaryFade {
    private var time:Double?
    private var opacity=SIMD4<Float>.zero
    mutating func update(_ target:SIMD4<Float>,at now:Double)->SIMD4<Float> {
        guard now.isFinite else{self = .init();return target}
        guard let previous=time,now>=previous,now-previous<=0.2 else {
            time=now;opacity=target;return opacity
        }
        let dt=Float(now-previous);time=now
        for i in 0..<4 {
            if target[i]>=0.8 {opacity[i]=target[i]} // Urgent warning is immediate.
            else {
                let tau:Float=target[i]>opacity[i] ? 0.06:0.22
                opacity[i]+=(target[i]-opacity[i])*(1-exp(-dt/tau))
            }
        }
        return opacity
    }
}
