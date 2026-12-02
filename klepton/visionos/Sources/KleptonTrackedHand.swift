import Foundation
#if os(visionOS)
import ARKit
import simd

enum KleptonTrackedHand {
    // Index 1 is wrist. The next 24 joints match SteamVR's anatomical order.
    // Root and auxiliary bones are derived by the native retargeter.
    private static let joints: [HandSkeleton.JointName] = [
        .wrist,
        .thumbKnuckle, .thumbIntermediateBase, .thumbIntermediateTip, .thumbTip,
        .indexFingerMetacarpal, .indexFingerKnuckle, .indexFingerIntermediateBase, .indexFingerIntermediateTip, .indexFingerTip,
        .middleFingerMetacarpal, .middleFingerKnuckle, .middleFingerIntermediateBase, .middleFingerIntermediateTip, .middleFingerTip,
        .ringFingerMetacarpal, .ringFingerKnuckle, .ringFingerIntermediateBase, .ringFingerIntermediateTip, .ringFingerTip,
        .littleFingerMetacarpal, .littleFingerKnuckle, .littleFingerIntermediateBase, .littleFingerIntermediateTip, .littleFingerTip,
    ]

    static func frame(_ anchor: HandAnchor?) -> KleptonHandJoints {
        var poses = [Float](repeating: 0, count: 182), valid: UInt32 = 0, tracked: UInt32 = 0
        if let anchor, anchor.isTracked, let skeleton = anchor.handSkeleton {
            for (index, name) in joints.enumerated() {
                let joint = skeleton.joint(name)
                // Apple explicitly recommends using plausible joint transforms
                // for custom gestures even when fingers occlude one another.
                let world = anchor.originFromAnchorTransform * joint.anchorFromJointTransform
                let q = simd_quatf(world).vector, p = world.columns.3, slot = index+1
                poses.replaceSubrange((slot*7)..<(slot*7+7), with: [p.x,p.y,p.z,q.x,q.y,q.z,q.w])
                valid |= 1 << slot
                if joint.isTracked { tracked |= 1 << slot }
            }
        }
        return KleptonHandJoints(poses: poses, valid: valid, tracked: tracked)
    }

    static func publish(_ anchor: HandAnchor?, hand: Int, at time: TimeInterval, record: Bool = true,gripReference:[Float]?=nil) {
        let f = frame(anchor)
        if let gripReference {
            guard gripReference.count==7 else {
                kl_hand_frame_publish(Int32(hand),time,0,nil);return
            }
            gripReference.withUnsafeBufferPointer {reference in f.poses.withUnsafeBufferPointer {
                kl_hand_frame_publish_reference(Int32(hand),time,f.valid,f.tracked,$0.baseAddress,reference.baseAddress)
            }}
        } else {f.poses.withUnsafeBufferPointer {
            kl_hand_frame_publish_confidence(Int32(hand),time,f.valid,f.tracked,$0.baseAddress)
        }
        }
        if record { capture(f, hand: hand, at: time) }
    }

    private static func capture(_ f: KleptonHandJoints, hand: Int, at time: TimeInterval) {
        KleptonHandCapture.shared.record(poses: f.poses, tracked: f.tracked, valid: f.valid,
            hand: hand, at: time, gameReady: kl_vulkan_frame_serial() > 0)
    }

    static func record(_ anchor: HandAnchor?, hand: Int, at time: TimeInterval) {
        guard KleptonHandCapture.shared.active else { return }
        capture(frame(anchor), hand: hand, at: time)
    }
}
#endif
