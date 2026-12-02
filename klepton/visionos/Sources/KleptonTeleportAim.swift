import simd

struct KleptonTeleportAim {
    private var filter=KleptonHandPoseFilter()
    private var time:Double?
    mutating func reset(){self = .init()}
    mutating func update(_ gesture:KleptonTeleportGesture,at observedAt:Double)
        -> (position:SIMD3<Float>,orientation:simd_quatf)? {
        guard observedAt.isFinite else {reset();return nil}
        if let time,observedAt<time {reset();return nil}
        // The pose filter distinguishes identical samples from same-time
        // corrections. A timestamp alone cannot certify an unchanged ray or
        // let invalid geometry reuse the last valid aim.
        let pose=filter.update(position:gesture.rayOrigin,orientation:gesture.aimOrientation,
                               pinchClosing:false,gripping:false,at:observedAt)
        time=observedAt;return pose
    }
}
