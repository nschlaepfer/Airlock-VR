import Foundation
import simd

@main enum GesturePreviewTests {
    static var checks = 0
    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        if !condition() { fatalError(message) }
    }
    static func near(_ a: SIMD3<Float>, _ b: SIMD3<Float>, tolerance: Float = 0.00002) -> Bool {
        simd_length(a - b) < tolerance
    }
    static func position(_ instance: KleptonGesturePreviewInstance) -> SIMD3<Float> {
        SIMD3(instance.transform[3].x, instance.transform[3].y, instance.transform[3].z)
    }
    static func mirrored(_ v: SIMD3<Float>) -> SIMD3<Float> { SIMD3(-v.x, v.y, v.z) }
    static func main() {
        expect(MemoryLayout<KleptonGesturePreviewVertex>.stride == 32, "Metal vertex ABI")
        expect(MemoryLayout<KleptonGesturePreviewInstance>.stride == 80, "Metal instance ABI")
        expect(KleptonGesturePreview.instanceCount * 80 <= 4096, "Small constant-buffer upload")
        expect(KleptonGesturePreview.vertices.count == 504, "Bounded reusable mesh")
        for v in KleptonGesturePreview.vertices {
            expect(abs(simd_length(SIMD3(v.normal.x, v.normal.y, v.normal.z)) - 1) < 0.00001, "Unit sphere normal")
            expect(v.position.w == 1 && v.normal.w == 0, "Homogeneous vertex layout")
        }
        // Repeated updates must not resize or copy the uniquely owned part array.
        let right = KleptonGesturePreview(), left = KleptonGesturePreview()
        let address = right.instances.withUnsafeBufferPointer { UInt(bitPattern: $0.baseAddress!) }
        for kind in KleptonGesturePreviewKind.allCases {
            for step in 0...240 {
                let time = Double(step) * KleptonGesturePreview.duration / 240
                let a = right.update(kind: kind, hand: .right, time: time)
                let b = left.update(kind: kind, hand: .left, time: time)
                expect(a.stage == b.stage && a.contact == b.contact, "Handedness must not change gesture stage")
                expect(right.instances.count == 38 && left.instances.count == 38, "Fixed part count")
                expect(address == right.instances.withUnsafeBufferPointer { UInt(bitPattern: $0.baseAddress!) }, "Update allocated a new array")
                for finger in KleptonGesturePreviewFinger.allCases {
                    let r = right.digitPose(finger), l = left.digitPose(finger)
                    expect(near(mirrored(r.root), l.root) && near(mirrored(r.proximal), l.proximal)
                        && near(mirrored(r.distal), l.distal) && near(mirrored(r.tip), l.tip), "Mirrored joint identity")
                    expect(r.proximal.z >= r.root.z - 0.001, "Finger must flex toward palm")
                    if finger == .thumb {
                        expect(abs(simd_distance(r.proximal, r.root) - 0.15) < 0.0001, "Thumb basal length")
                        expect(abs(simd_distance(r.distal, r.proximal) - 0.22) < 0.0001, "Thumb proximal length")
                        expect(abs(simd_distance(r.tip, r.distal) - 0.17) < 0.0001, "Thumb distal length")
                    }
                }
                for i in 0..<38 {
                    let r = right.instances[i], l = left.instances[i]
                    expect(near(mirrored(position(r)), position(l)), "Mirrored mesh centers")
                    expect(r.color == l.color, "Mirroring must retain finger emphasis")
                    for column in 0..<4 { for row in 0..<4 {
                        expect(r.transform[column][row].isFinite && l.transform[column][row].isFinite, "Finite transform")
                    }}
                    // Exact axis-aligned support of a transformed unit sphere.
                    for axis in 0..<3 {
                        let extent = sqrt(pow(r.transform[0][axis], 2) + pow(r.transform[1][axis], 2) + pow(r.transform[2][axis], 2))
                        expect(abs(r.transform[3][axis]) + extent < 1, "Model escaped normalized bounds")
                    }
                    expect(r.color.w == (kind == .none ? 0 : 1), "None must be invisible")
                }
            }
        }
        let duration = KleptonGesturePreview.duration
        for hand in KleptonGesturePreviewHand.allCases {
            right.update(kind: .fire, hand: hand, time: 0)
            let openIndex = right.digitPose(.index), openThumb = right.digitPose(.thumb)
            let openRing = right.digitPose(.ring)
            expect(right.frame.stage == .ready, "Ready interval")
            expect(openIndex.tip.y > 0.65, "Pointer starts straight")
            expect(openRing.tip.z > 0.2, "Other fingers curled for gun")
            right.update(kind: .fire, hand: hand, time: duration * 0.45)
            let pulled = right.digitPose(.index)
            expect(right.frame.stage == .held, "Held interval")
            expect(pulled.tip.z > openIndex.tip.z + 0.2 && pulled.tip.y < openIndex.tip.y - 0.4, "Trigger curls only pointer into palm")
            // Independent anatomical convention, validated against Valve's hand
            // references in pew_reference_geometry.swift: in right-handed space
            // cross(index-wrist, little-wrist) points inward for RIGHT, and its
            // negation points inward for LEFT. Mere mirror parity cannot catch
            // two correctly mirrored meshes carrying swapped hand labels.
            let wrist = position(right.instances[1])
            let littleRoot = right.digitPose(.little).root
            for angle: Float in [0, 0.7, 2.3] {
                let rotation = simd_quatf(angle: angle, axis: simd_normalize(SIMD3<Float>(1, 2, 3)))
                let indexAxis = rotation.act(pulled.root - wrist)
                let littleAxis = rotation.act(littleRoot - wrist)
                let inward = simd_normalize(simd_cross(indexAxis, littleAxis)) * (hand == .right ? Float(1) : Float(-1))
                expect(simd_dot(rotation.act(pulled.proximal - openIndex.proximal), inward) > 0.15,
                       "Anatomical hand label must curl inward at MCP: \(hand)")
                expect(simd_dot(rotation.act(pulled.tip - openIndex.tip), inward) > 0.2,
                       "Anatomical hand label must curl tip inward: \(hand)")
            }
            expect(near(right.digitPose(.thumb).tip, openThumb.tip), "Trigger keeps thumb up")
            expect(near(right.digitPose(.ring).tip, openRing.tip), "Trigger keeps support fingers still")
            right.update(kind: .fire, hand: hand, time: duration * 0.9)
            expect(near(right.digitPose(.index).tip, openIndex.tip), "Release returns pointer")
            for kind in [KleptonGesturePreviewKind.magazineEject, .slideRelease, .teleport] {
                right.update(kind: kind, hand: hand, time: 0)
                let target: KleptonGesturePreviewFinger = kind == .magazineEject ? .ring : .middle
                let other: KleptonGesturePreviewFinger = target == .ring ? .middle : .ring
                let otherStart = right.digitPose(other).tip
                expect(simd_distance(right.digitPose(.thumb).tip, right.digitPose(target).tip) > 0.3, "Pinch begins separated")
                right.update(kind: kind, hand: hand, time: duration * 0.45)
                expect(right.frame.highlightedFinger == target, "Eject ring versus slide/teleport middle identity")
                expect(right.frame.contact, "Contact stage")
                expect(simd_distance(right.digitPose(.thumb).tip, right.digitPose(target).tip) < 0.018, "Thumb meets correct fingertip kind=\(kind) hand=\(hand) distance=\(simd_distance(right.digitPose(.thumb).tip, right.digitPose(target).tip))")
                expect(near(right.digitPose(other).tip, otherStart), "Non-target finger must stay still")
                expect(right.digitPose(.index).tip.y > 0.65, "Pinches retain pointing finger")
                right.update(kind: kind, hand: hand, time: duration * 0.9)
                expect(!right.frame.contact, "Pinch release is explicit")
                expect(simd_distance(right.digitPose(.thumb).tip, right.digitPose(target).tip) > 0.3, "Pinch visibly reopens")
            }
            right.update(kind: .teleportCancel, hand: hand, time: 0)
            let cancelStart = right.digitPose(.index).tip
            right.update(kind: .teleportCancel, hand: hand, time: duration * 0.45)
            expect(right.digitPose(.index).tip.y < cancelStart.y - 0.4, "Cancel explicitly bends pointing finger")
        }
        for badTime in [Double.nan, Double.infinity, -Double.infinity] {
            right.update(kind: .fire, hand: .right, time: badTime)
            expect(right.frame.stage == .ready && right.frame.progress == 0, "Invalid clocks show initial pose")
        }
        right.update(kind: .fire, hand: .right, time: -duration * 0.5)
        expect(right.frame.stage == .held, "Negative time wraps deterministically")
        print("\(checks) gesture-preview checks passed; 504 reusable vertices / 38 parts. Synthetic geometry only; headset readability unverified.")
    }
}
