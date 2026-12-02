import simd

// Experimental gesture geometry. Uses observed joints, not predicted visual
// poses. The middle pinch cannot seize the existing menu/grip controls unless
// the index points. Closed/relaxed unused fingers require an established grip
// or an already active aim, plus the adapter that keeps shared poses physical.
struct KleptonTeleportGesture {
    var pointing:Bool
    var pinch:Float
    var fingersClear:Bool
    var carryingPose:Bool=false
    var rayOrigin:SIMD3<Float>
    var rayDirection:SIMD3<Float>
    var available:Bool {fingersClear || carryingPose}
    var claimsInput:Bool {pointing && available && pinch>0.35}

    // OpenVR's local forward is -Z. Keep world up when possible and choose a
    // nonparallel reference for near-vertical pointing. Both hands share it.
    var aimOrientation:simd_quatf {
        let z = -rayDirection
        let up:SIMD3<Float>=abs(z.y)<0.95 ? SIMD3(0,1,0):SIMD3(0,0,1)
        let x=simd_normalize(simd_cross(up,z)),y=simd_cross(z,x)
        return simd_normalize(simd_quatf(simd_float3x3(x,y,z)))
    }

    static func measure(_ sample:KleptonHandSample,scale:Float,allowCarrying:Bool=false)->Self? {
        guard sample.tracked,sample.fingers.count==4,scale.isFinite,scale>=0.65,scale<=1.5,
              let thumb=sample.thumb,let knuckle=sample.fingers[0].knuckle,
              let middle=sample.indexMiddle,let tip=sample.fingers[0].tip,
              let target=sample.fingers[1].tip else{return nil}
        let points=[thumb,knuckle,middle,tip,target]
        guard points.allSatisfy({$0.x.isFinite && $0.y.isFinite && $0.z.isFinite}) else{return nil}
        let first=middle-knuckle,last=tip-middle,direction=tip-knuckle
        guard simd_length(first)>0.005,simd_length(last)>0.005,simd_length(direction)>0.005 else{return nil}
        let pointing=simd_length(direction)/scale>0.055 && simd_dot(simd_normalize(first),simd_normalize(last))>0.75
        let pinch=max(0,min(1,(0.05-simd_distance(thumb,target)/scale)/0.025))
        var clear=true
        for i in 2...3 {
            guard let base=sample.fingers[i].base,let knuckle=sample.fingers[i].knuckle,let tip=sample.fingers[i].tip,
                  [base,knuckle,tip].allSatisfy({$0.x.isFinite && $0.y.isFinite && $0.z.isFinite}) else{return nil}
            clear = clear && simd_distance((base+knuckle)/2,tip)/scale>0.055
        }
        return .init(pointing:pointing,pinch:pinch,fingersClear:clear,carryingPose:allowCarrying && !clear,
                     rayOrigin:tip,rayDirection:simd_normalize(direction))
    }
}
