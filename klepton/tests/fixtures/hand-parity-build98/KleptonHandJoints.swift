import Foundation
import simd

// A plausible ARKit transform can remain useful when its tracking flag is
// false. Keep validity and tracking confidence separate across every consumer.
// The caller still requires a tracked hand anchor; this never creates a hand.
struct KleptonHandJoints {
    static let mask: UInt32 = 0x03fffffe
    private(set) var poses = [Float](repeating: 0, count: 182)
    private(set) var valid: UInt32 = 0
    private(set) var tracked: UInt32 = 0

    init(poses input: [Float], valid requested: UInt32, tracked: UInt32) {
        guard input.count == 182 else { return }
        for i in 1..<26 where requested & (1 << i) != 0 {
            let o = i*7, p = SIMD3(input[o],input[o+1],input[o+2])
            let q = SIMD4(input[o+3],input[o+4],input[o+5],input[o+6])
            let n = simd_length_squared(q)
            guard p.x.isFinite, p.y.isFinite, p.z.isFinite,
                  abs(p.x)<=10000, abs(p.y)<=10000, abs(p.z)<=10000,
                  n.isFinite, n>=0.25, n<=4 else { continue }
            let unit = q/sqrt(n)
            poses.replaceSubrange(o..<(o+7), with: [p.x,p.y,p.z,unit.x,unit.y,unit.z,unit.w])
            valid |= 1 << i
        }
        guard valid & 2 != 0 else { poses = .init(repeating:0,count:182); valid=0; return }
        let wrist = point(1)!
        for i in 2..<26 where valid & (1 << i) != 0 {
            guard simd_distance_squared(point(i)!,wrist)<=0.25 else {
                valid &= ~(1 << i)
                poses.replaceSubrange((i*7)..<(i*7+7),with:repeatElement(0,count:7))
                continue
            }
        }
        self.tracked = tracked & valid
    }

    func point(_ i: Int) -> SIMD3<Float>? {
        guard (1..<26).contains(i), valid & (1 << i) != 0 else { return nil }
        return SIMD3(poses[i*7],poses[i*7+1],poses[i*7+2])
    }
}
