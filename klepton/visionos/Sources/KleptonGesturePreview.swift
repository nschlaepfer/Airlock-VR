import Foundation
import simd

// Original illustrative geometry. These poses are examples, never tracked input,
// interaction predictions, or evidence that the corresponding game action worked.
enum KleptonGesturePreviewKind: Int, CaseIterable {
    case none, fire, magazineEject, slideRelease, teleport, teleportCancel
}
enum KleptonGesturePreviewHand: Int, CaseIterable { case left, right }
enum KleptonGesturePreviewFinger: Int, CaseIterable { case thumb, index, middle, ring, little }
enum KleptonGesturePreviewStage: Int { case ready, moving, held, release }

struct KleptonGesturePreviewVertex {
    var position: SIMD4<Float>
    var normal: SIMD4<Float>
}
struct KleptonGesturePreviewInstance {
    var transform: simd_float4x4
    var color: SIMD4<Float>
}
struct KleptonGesturePreviewFrame {
    var stage: KleptonGesturePreviewStage
    var progress: Float
    var highlightedFinger: KleptonGesturePreviewFinger
    var contact: Bool
}
struct KleptonGesturePreviewDigitPose {
    var root: SIMD3<Float>
    var proximal: SIMD3<Float>
    var distal: SIMD3<Float>
    var tip: SIMD3<Float>
}

// Palm-facing canonical LEFT hand: thumb on the viewer's left (-X), fingers +Y,
// flexion toward the viewer (+Z). Right is an X reflection, NOT a finger reorder.
// In right-handed coordinates cross(index-wrist, little-wrist) points inward
// for RIGHT; LEFT uses its negation. Tests anchor labels to that convention.
// Before the HUD's view transform every part fits x/y/z in [-1, 1]. Geometry is
// uploaded once; the uniquely owned 38-instance array is overwritten in place.
final class KleptonGesturePreview {
    static let duration: Double = 2.2
    static let instanceCount = 38
    static let vertices: [KleptonGesturePreviewVertex] = {
        let slices = 12, rings = 8
        var result: [KleptonGesturePreviewVertex] = []
        result.reserveCapacity((rings - 1) * slices * 6)
        func vertex(_ ring: Int, _ slice: Int) -> KleptonGesturePreviewVertex {
            let latitude = Float(ring) * .pi / Float(rings)
            let longitude = Float(slice) * 2 * .pi / Float(slices)
            let p = SIMD3<Float>(sin(latitude) * cos(longitude), cos(latitude), sin(latitude) * sin(longitude))
            return .init(position: SIMD4(p, 1), normal: SIMD4(p, 0))
        }
        for ring in 0..<rings { for slice in 0..<slices {
            let a = vertex(ring, slice), b = vertex(ring + 1, slice)
            let c = vertex(ring + 1, slice + 1), d = vertex(ring, slice + 1)
            if ring > 0 { result.append(a); result.append(b); result.append(d) }
            if ring + 1 < rings { result.append(d); result.append(b); result.append(c) }
        }}
        return result
    }()

    private(set) var instances = [KleptonGesturePreviewInstance](repeating:
        .init(transform: matrix_identity_float4x4, color: SIMD4(0, 0, 0, 0)), count: instanceCount)
    private(set) var frame = KleptonGesturePreviewFrame(stage: .ready, progress: 0, highlightedFinger: .index, contact: false)
    private var kind: KleptonGesturePreviewKind = .none
    private var hand: KleptonGesturePreviewHand = .right
    private var amount: Float = 0

    @discardableResult func update(kind: KleptonGesturePreviewKind, hand: KleptonGesturePreviewHand,
                                  time: Double) -> KleptonGesturePreviewFrame {
        self.kind = kind; self.hand = hand
        // Bad clocks show the initial example; they cannot introduce NaN matrices.
        let wrapped = time.isFinite ? time.truncatingRemainder(dividingBy: Self.duration) : 0
        let phase = Float((wrapped < 0 ? wrapped + Self.duration : wrapped) / Self.duration)
        let stage: KleptonGesturePreviewStage
        if phase < 0.18 || phase >= 0.8 { stage = .ready; amount = 0 }
        else if phase < 0.36 { stage = .moving; amount = Self.ease((phase - 0.18) / 0.18) }
        else if phase < 0.59 { stage = .held; amount = 1 }
        else { stage = .release; amount = 1 - Self.ease((phase - 0.59) / 0.21) }
        let target: KleptonGesturePreviewFinger = kind == .magazineEject ? .ring :
            (kind == .slideRelease || kind == .teleport ? .middle : .index)
        frame = .init(stage: stage, progress: phase, highlightedFinger: target,
                      contact: (kind == .magazineEject || kind == .slideRelease || kind == .teleport) && amount > 0.92)
        let opaque: Float = kind == .none ? 0 : 1
        let base = SIMD4<Float>(0.68, 0.75, 0.80, opaque)
        ellipsoid(0, center: SIMD3(0, -0.15, -0.035), radii: SIMD3(0.36, 0.31, 0.105), color: base)
        ellipsoid(1, center: SIMD3(0.005 * mirror, -0.47, -0.05), radii: SIMD3(0.205, 0.185, 0.10), color: base)
        ellipsoid(2, center: SIMD3(-0.255 * mirror, -0.20, 0.005), radii: SIMD3(0.145, 0.18, 0.11), color: base)
        for rawFinger in 0..<5 {
            let finger = KleptonGesturePreviewFinger(rawValue: rawFinger)!
            let pose = digitPose(finger)
            let isActive = finger == target || (finger == .thumb && kind != .fire && kind != .teleportCancel)
            let tint = isActive ? SIMD4<Float>(0.26, 0.84, 0.91, opaque) : base
            let tipTint = isActive && frame.contact ? SIMD4<Float>(1.0, 0.77, 0.30, opaque) : tint
            let radius: Float = finger == .thumb ? 0.066 : (finger == .little ? 0.047 : 0.056)
            let slot = 3 + finger.rawValue * 7
            segment(slot, from: pose.root, to: pose.proximal, radius: radius, color: tint)
            segment(slot + 1, from: pose.proximal, to: pose.distal, radius: radius * 0.91, color: tint)
            segment(slot + 2, from: pose.distal, to: pose.tip, radius: radius * 0.82, color: tint)
            ellipsoid(slot + 3, center: pose.root, radii: SIMD3(repeating: radius), color: tint)
            ellipsoid(slot + 4, center: pose.proximal, radii: SIMD3(repeating: radius * 0.97), color: tint)
            ellipsoid(slot + 5, center: pose.distal, radii: SIMD3(repeating: radius * 0.88), color: tint)
            ellipsoid(slot + 6, center: pose.tip, radii: SIMD3(repeating: radius * 0.85), color: tipTint)
        }
        return frame
    }

    // Exposed to test anatomical identity and contact without inspecting colors.
    // Returns four joint centers by value; no skeleton array is allocated.
    func digitPose(_ finger: KleptonGesturePreviewFinger) -> KleptonGesturePreviewDigitPose {
        var p = finger == .thumb ? thumbPose() : fingerPose(finger)
        p.root.x *= mirror; p.proximal.x *= mirror; p.distal.x *= mirror; p.tip.x *= mirror
        return p
    }
    private var mirror: Float { hand == .right ? -1 : 1 }
    private static func ease(_ x: Float) -> Float { let t = min(1, max(0, x)); return t * t * (3 - 2 * t) }

    private func fingerPose(_ finger: KleptonGesturePreviewFinger) -> KleptonGesturePreviewDigitPose {
        let root: SIMD3<Float>, lengths: SIMD3<Float>, spread: Float
        switch finger {
        case .index: root = SIMD3(-0.24, 0.115, 0); lengths = SIMD3(0.25, 0.175, 0.135); spread = -0.06
        case .middle: root = SIMD3(-0.075, 0.16, 0); lengths = SIMD3(0.28, 0.19, 0.14); spread = -0.015
        case .ring: root = SIMD3(0.105, 0.125, 0); lengths = SIMD3(0.255, 0.18, 0.135); spread = 0.025
        case .little: root = SIMD3(0.27, 0.035, 0); lengths = SIMD3(0.20, 0.145, 0.11); spread = 0.10
        case .thumb: preconditionFailure("Thumb uses its own opposition chain")
        }
        let curl: Float
        switch kind {
        case .none: curl = 0.08
        case .fire: curl = finger == .index ? amount * 0.88 : 0.95
        case .magazineEject:
            curl = finger == .ring ? amount * 0.96 : (finger == .index ? 0.04 : 0.45)
        case .slideRelease:
            curl = finger == .middle ? amount * 0.96 : (finger == .index ? 0.04 : 0.45)
        case .teleport: curl = finger == .middle ? amount * 0.96 : 0.04
        case .teleportCancel: curl = finger == .index ? amount * 0.92 : (finger == .middle ? 0.96 : 0.04)
        }
        // Positive flexion bends into the palm, not through the back of the hand.
        let mcp = curl * 1.0, pip = curl * 1.45, dip = curl * 0.65
        func link(_ angle: Float, _ length: Float) -> SIMD3<Float> {
            SIMD3(sin(spread) * cos(angle), cos(spread) * cos(angle), sin(angle)) * length
        }
        let proximal = root + link(mcp, lengths.x)
        let distal = proximal + link(mcp + pip, lengths.y)
        let tip = distal + link(mcp + pip + dip, lengths.z)
        return .init(root: root, proximal: proximal, distal: distal, tip: tip)
    }

    private func thumbPose() -> KleptonGesturePreviewDigitPose {
        let root = SIMD3<Float>(-0.28, -0.20, 0.055)
        let openDirection = simd_normalize(SIMD3<Float>(-0.62, 0.78, 0.08))
        let openTip = root + openDirection * 0.54
        let targetFinger: KleptonGesturePreviewFinger = kind == .magazineEject ? .ring : .middle
        let opposition: Float = kind == .fire || kind == .none ? 0 : (kind == .teleportCancel ? 1 : amount)
        let fingerTip = fingerPose(targetFinger).tip
        let target = simd_mix(openTip, fingerTip, SIMD3(repeating: opposition))
        let targetDirection = simd_normalize(target - root)
        let firstDirection = simd_normalize(simd_mix(openDirection, targetDirection, SIMD3(repeating: opposition)))
        let proximal = root + firstDirection * 0.15
        // Two-link IK supplies opposition without stretching the thumb. A pole
        // toward +Y keeps its knuckle arc legible in a small three-quarter view.
        let delta = target - proximal
        let distance = max(0.0001, min(0.3899, simd_length(delta)))
        let axis = simd_normalize(delta)
        let along = (0.22 * 0.22 - 0.17 * 0.17 + distance * distance) / (2 * distance)
        let height = sqrt(max(0, 0.22 * 0.22 - along * along))
        var pole = SIMD3<Float>(0, 1, 0) - axis * simd_dot(SIMD3<Float>(0, 1, 0), axis)
        if simd_length_squared(pole) < 0.0001 { pole = SIMD3(0, 0, 1) }
        let distal = proximal + axis * along + simd_normalize(pole) * height
        return .init(root: root, proximal: proximal, distal: distal, tip: proximal + axis * distance)
    }

    private func ellipsoid(_ slot: Int, center: SIMD3<Float>, radii: SIMD3<Float>, color: SIMD4<Float>) {
        instances[slot].transform = simd_float4x4(SIMD4(radii.x, 0, 0, 0), SIMD4(0, radii.y, 0, 0),
                                                 SIMD4(0, 0, radii.z, 0), SIMD4(center, 1))
        instances[slot].color = color
    }
    private func segment(_ slot: Int, from a: SIMD3<Float>, to b: SIMD3<Float>, radius: Float, color: SIMD4<Float>) {
        let delta = b - a, length = max(0.0001, simd_length(delta)), y = delta / length
        let pole = abs(y.z) < 0.9 ? SIMD3<Float>(0, 0, 1) : SIMD3<Float>(1, 0, 0)
        let x = simd_normalize(simd_cross(y, pole)), z = simd_cross(x, y)
        instances[slot].transform = simd_float4x4(SIMD4(x * radius, 0), SIMD4(y * (length * 0.5 + radius * 0.4), 0),
                                                 SIMD4(z * radius, 0), SIMD4((a + b) * 0.5, 1))
        instances[slot].color = color
    }
}
