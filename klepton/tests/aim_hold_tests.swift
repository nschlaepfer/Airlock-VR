// Host checks for the Pew aim hold in KleptonHandPoseFilter (visionos/Sources/KleptonHandPoseFilter.swift). Run from
// klepton/:
//   mkdir -p build/aim && cp tests/aim_hold_tests.swift build/aim/main.swift && xcrun swiftc -O \
//     visionos/Sources/KleptonHandPoseFilter.swift build/aim/main.swift -o build/aim/run && build/aim/run
import Foundation
import simd

var failures = 0, checks = 0
func check(_ ok: Bool, _ what: String) {
    checks += 1
    if !ok { failures += 1; print("FAIL \(what)") }
}
func degrees(_ a: simd_quatf, _ b: simd_quatf) -> Float {
    2 * acos(min(1, abs(simd_dot(a.vector, b.vector)))) * 180 / .pi
}
let up = SIMD3<Float>(0, 1, 0)
func yaw(_ d: Float) -> simd_quatf { simd_quatf(angle: d * .pi / 180, axis: up) }
let hand = SIMD3<Float>(0.2, 1.1, -0.3)

for hz in [60.0, 90.0, 120.0] {
    let dt = 1 / hz
    var f = KleptonHandPoseFilter(), t = 1.0
    var last: (position: SIMD3<Float>, orientation: simd_quatf)!
    func step(_ q: simd_quatf, _ p: SIMD3<Float> = hand, ready: Bool = false, hold: Bool = false,
              gripping: Bool = false) -> (position: SIMD3<Float>, orientation: simd_quatf) {
        t += dt
        last = f.update(position: p, orientation: q, pinchClosing: false, gripping: gripping, at: t,
                        aimReady: ready, aimHold: hold)!
        return last
    }

    // Settle aiming straight ahead with the finger ready.
    for _ in 0..<Int(hz) { _ = step(yaw(0), ready: true) }
    check(degrees(last.orientation, yaw(0)) < 0.2, "settles on the aim (\(hz) Hz)")

    // The pull rotates the hand 8 degrees over 150 ms: the gun keeps its aim.
    let pullFrames = Int(0.15 * hz)
    var worst: Float = 0
    for i in 1...pullFrames { worst = max(worst, degrees(step(yaw(8 * Float(i) / Float(pullFrames)), hold: true).orientation, yaw(0))) }
    check(worst < 0.2, "an 8 degree pull rotation is held out of the aim (moved \(worst) degrees, \(hz) Hz)")
    check(f.aimHeldFor > 0.1, "the hold reports its age")

    // The finger opens: the aim eases back to the hand over ~120 ms, with no jump.
    var biggestStep: Float = 0, previous = last.orientation
    for _ in 0..<Int(0.2 * hz) {
        let o = step(yaw(8), ready: false).orientation
        biggestStep = max(biggestStep, degrees(o, previous)); previous = o
    }
    check(biggestStep < 3.5, "easing back has no snap (largest step \(biggestStep) degrees, \(hz) Hz)")
    check(degrees(last.orientation, yaw(8)) < 1, "after the ease the aim follows the hand again")

    // A deliberate move during the pull (25 degrees) lets go, and stays let go for the rest of that pull.
    for _ in 0..<Int(hz) { _ = step(yaw(8), ready: true) }
    for i in 1...Int(0.1 * hz) { _ = step(yaw(8 + 25 * Float(i) / Float(Int(0.1 * hz))), hold: true) }
    for _ in 0..<Int(0.3 * hz) { _ = step(yaw(33), hold: true) }
    check(degrees(last.orientation, yaw(33)) < 2, "a deliberate retarget is followed, not held back")
    for _ in 0..<Int(0.1 * hz) { _ = step(yaw(10), hold: true) }
    check(degrees(last.orientation, yaw(8)) > 0.5 || degrees(last.orientation, yaw(10)) < 3,
          "after letting go it does not snap back to the old aim mid-pull")

    // A pull held longer than 0.6 s lets go (automatic weapons, a forgotten curl).
    for _ in 0..<Int(hz) { _ = step(yaw(0), ready: true) }
    for _ in 0..<Int(0.3 * hz) { _ = step(yaw(6), hold: true) }
    check(degrees(last.orientation, yaw(0)) < 0.3, "held at 0.3 s")
    for _ in 0..<Int(0.6 * hz) { _ = step(yaw(6), hold: true) }
    check(degrees(last.orientation, yaw(6)) < 1, "released after the longest hold")

    // Gripping (picking something up) never holds the aim.
    for _ in 0..<Int(hz) { _ = step(yaw(0), ready: true) }
    for _ in 0..<Int(0.15 * hz) { _ = step(yaw(6), hold: true, gripping: true) }
    check(degrees(last.orientation, yaw(6)) < 1.5, "a grip is tracked, not held")

    // Position is held too, within 5 cm; a larger move lets go.
    for _ in 0..<Int(hz) { _ = step(yaw(0), hand, ready: true) }
    for _ in 0..<Int(0.1 * hz) { _ = step(yaw(0), hand + SIMD3(0, -0.02, 0), hold: true) }
    check(simd_distance(last.position, hand) < 0.002, "a 2 cm dip during the pull is held")
    for _ in 0..<Int(0.1 * hz) { _ = step(yaw(0), hand + SIMD3(0, -0.08, 0), hold: true) }
    check(simd_distance(last.position, hand + SIMD3(0, -0.08, 0)) < 0.02, "an 8 cm move lets go")
}

// Without the Pew flags the filter is unchanged: same output as a filter that never sees them.
do {
    var a = KleptonHandPoseFilter(), b = KleptonHandPoseFilter()
    var t = 1.0, identical = true
    for i in 0..<300 {
        t += 1 / 90
        let q = yaw(Float(i % 40) - 20), p = hand + SIMD3(Float(i % 7) * 0.002, 0, 0)
        let x = a.update(position: p, orientation: q, pinchClosing: i % 50 < 10, gripping: false, at: t)!
        let y = b.update(position: p, orientation: q, pinchClosing: i % 50 < 10, gripping: false, at: t,
                         aimReady: false, aimHold: false)!
        identical = identical && x.orientation.vector == y.orientation.vector && x.position == y.position
    }
    check(identical, "no Pew flags, bit-for-bit the same output")
}

// KleptonAimPull decides which frames are a pull (hold) and which keep the aim live (ready).
for hz in [60.0, 90.0, 120.0] {
    let dt = 1 / hz
    var g = KleptonAimPull(), t = 0.0
    func at(_ amount: Float, pressed: Bool = false, armed: Bool = true, posture: Bool = true) -> (ready: Bool, hold: Bool) {
        t += dt
        return g.update(posture: posture, armed: armed, pressed: pressed, amount: amount, at: t)
    }
    var r = at(0.1)
    check(r.ready && !r.hold, "a straight armed finger keeps the aim live (\(hz) Hz)")

    // A pull from 0.1 to 0.7 over 150 ms holds from the first curled frame through the shot.
    let frames = Int(0.15 * hz)
    var heldThroughout = true, liveBefore = true
    for i in 1...frames {
        let a = 0.1 + 0.6 * Float(i) / Float(frames)
        r = at(a, pressed: a >= 0.65)
        if a > KleptonAimPull.curlStart { heldThroughout = heldThroughout && r.hold && !r.ready }
        else { liveBefore = liveBefore && r.ready && !r.hold }
    }
    check(heldThroughout, "a pull holds from the first curled frame to the shot (\(hz) Hz)")
    check(liveBefore, "the aim stays live until the curl starts (\(hz) Hz)")
    for _ in 0..<Int(0.3 * hz) { r = at(0.7, pressed: true) }
    check(r.hold, "held while the shot is down (the filter caps how long)")

    // Opening after the shot: held while still pressed, let go once the gate releases, live again when straight.
    r = at(0.5, pressed: true)
    check(r.hold, "held while the gate is still pressed")
    r = at(0.38)
    check(!r.hold && r.ready, "an opening finger lets go of the aim")
    r = at(0.2)
    check(r.ready && !r.hold, "straight again: live")

    // A finger that curls to 0.5 and rests there: held at first, let go within ~stallTime, and noise doesn't re-grab.
    for i in 1...Int(0.1 * hz) { r = at(0.2 + 0.3 * Float(i) / Float(Int(0.1 * hz))) }
    check(r.hold, "curling to 0.5 holds")
    let start = t
    var letGoAfter = -1.0, regrab = false
    for i in 0..<Int(2 * hz) {
        let noise: Float = i % 3 == 0 ? 0.012 : i % 3 == 1 ? -0.01 : 0
        r = at(0.5 + noise)
        if !r.hold && letGoAfter < 0 { letGoAfter = t - start } else if r.hold && letGoAfter >= 0 { regrab = true }
    }
    check(letGoAfter > 0 && letGoAfter <= KleptonAimPull.stallTime + 2 * dt,
          "a resting half-curled finger lets go (after \(letGoAfter) s, \(hz) Hz)")
    check(!regrab, "tracking noise at rest does not hold again (\(hz) Hz)")
    check(r.ready, "a resting finger keeps the aim live")

    // A fresh pull from the rest holds again, from its first frame past the resume rise.
    var heldBy: Float = -1
    for i in 1...Int(0.1 * hz) {
        let a = 0.5 + 0.2 * Float(i) / Float(Int(0.1 * hz))
        r = at(a, pressed: a >= 0.65)
        if r.hold && heldBy < 0 { heldBy = a }
    }
    check(heldBy > 0 && heldBy <= 0.5 + KleptonAimPull.resumeRise + 0.04, "a fresh pull from rest holds again (from \(heldBy))")
    check(r.hold, "and stays held to the shot")

    // Opening part-way and re-curling (no full release) counts from the lower point.
    for _ in 0..<Int(0.2 * hz) { r = at(0.38) }
    for _ in 0..<Int(0.2 * hz) { r = at(0.36) }
    check(!r.hold, "part-way open: not held")
    for i in 1...Int(0.08 * hz) { r = at(0.36 + 0.25 * Float(i) / Float(Int(0.08 * hz))) }
    check(r.hold, "a re-curl from part-way open holds")

    // Losing the gun posture or the gate's arming ends everything.
    r = at(0.7, pressed: true, posture: false)
    check(!r.ready && !r.hold, "no gun posture: neither")
    r = at(0.1, armed: false)
    check(!r.ready && !r.hold, "not armed: neither")
}

print("\(checks - failures) aim-hold checks passed, \(failures) failed")
if failures > 0 { exit(1) }
