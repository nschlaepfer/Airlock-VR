// Host checks for KleptonThrowAssist (visionos/Sources/KleptonHandGestures.swift, between its "Throw release assist"
// marks). Run from klepton/ (the checks are top-level code, so they compile as main.swift):
//   mkdir -p build/ta && { echo 'import Foundation; import simd'; sed -n '/Throw release assist (begin)/,/Throw release assist (end)/p' \
//     visionos/Sources/KleptonHandGestures.swift; } > build/ta/assist.swift && cp tests/throw_assist_tests.swift build/ta/main.swift \
//     && xcrun swiftc -O build/ta/assist.swift build/ta/main.swift -o build/ta/run && build/ta/run
import Foundation
import simd

var failures = 0, checks = 0
func check(_ ok: Bool, _ what: String) {
    checks += 1
    if !ok { failures += 1; print("FAIL \(what)") }
}
func near(_ a: Float, _ b: Float, _ tol: Float = 0.02) -> Bool { abs(a - b) <= tol }

let dt = 1.0 / 90
/// A swing along +z that peaks at `peak` m/s `peakAgo` seconds before the grip opens, then slows to `release` m/s.
func swing(_ assist: inout KleptonThrowAssist, peak: Float, release: Float, peakAgo: Double,
           start: Double = 0) -> (out: SIMD3<Float>, t: Double) {
    var t = start
    var out = SIMD3<Float>.zero
    let releaseAt = start + 0.4
    let peakAt = releaseAt - peakAgo
    while t < releaseAt - dt / 2 {
        let speed: Float = t <= peakAt ? peak * Float(max(0.2, (t - start) / max(0.001, peakAt - start)))
                                       : peak + (release - peak) * Float((t - peakAt) / peakAgo)
        out = assist.apply(linear: [0, 0, speed], angular: [0, 1, 0], gripping: true, at: t).linear
        t += dt
    }
    out = assist.apply(linear: [0, 0, release], angular: [0, 0.5, 0], gripping: false, at: releaseAt).linear
    return (out, releaseAt)
}

// The session's median throw: 2.2 m/s peak, 105 ms before release, 0.5 m/s at release.
do {
    var a = KleptonThrowAssist.controller
    let (out, t) = swing(&a, peak: 2.2, release: 0.5, peakAgo: 0.105)
    check(near(simd_length(out), 2.2, 0.05), "late release is handed the peak speed (got \(simd_length(out)))")
    check(out.z > 0 && near(out.x, 0) && near(out.y, 0), "in the peak's direction")
    if let r = a.lastRelease {
        check(near(r.speedAtRelease, 0.5) && near(r.assistedSpeed, 2.2, 0.05), "release is reported for the log")
        check(abs(r.peakAgo - 0.105) < 0.02, "peak timing is reported (\(r.peakAgo))")
    } else { check(false, "release is reported for the log") }
    // Held for the next frames, then back to tracked motion.
    let held = a.apply(linear: [0, 0, 0.3], angular: .zero, gripping: false, at: t + 0.05).linear
    check(near(simd_length(held), 2.2, 0.05), "held 50 ms after release")
    let after = a.apply(linear: [0, 0, 0.3], angular: .zero, gripping: false, at: t + 0.15).linear
    check(near(simd_length(after), 0.3), "released after the hold")
}

// A peak older than the window is not this throw's.
do {
    var a = KleptonThrowAssist.controller
    let (out, _) = swing(&a, peak: 2.2, release: 0.5, peakAgo: 0.30)
    check(simd_length(out) < 2.0, "a peak 300 ms back is outside a controller's window (got \(simd_length(out)))")
    var h = KleptonThrowAssist.hand
    let (outH, _) = swing(&h, peak: 2.2, release: 0.5, peakAgo: 0.18)
    check(near(simd_length(outH), 2.2, 0.08), "hands look 200 ms back (got \(simd_length(outH)))")
}

// A set-down or drop is left alone.
do {
    var a = KleptonThrowAssist.controller
    let (out, _) = swing(&a, peak: 0.8, release: 0.3, peakAgo: 0.1)
    check(near(simd_length(out), 0.3), "slow release untouched (got \(simd_length(out)))")
}

// A flick released at its fastest needs nothing.
do {
    var a = KleptonThrowAssist.controller
    let (out, _) = swing(&a, peak: 2.0, release: 1.9, peakAgo: 0.02)
    check(near(simd_length(out), 1.9), "release at full speed untouched (got \(simd_length(out)))")
}

// Grabbing again during the hold returns to tracked motion at once.
do {
    var a = KleptonThrowAssist.controller
    let (_, t) = swing(&a, peak: 2.5, release: 0.4, peakAgo: 0.1)
    let regrab = a.apply(linear: [0, 0, 0.2], angular: .zero, gripping: true, at: t + 0.02).linear
    check(near(simd_length(regrab), 0.2), "re-grab cancels the assist")
}

// Never without a grip release; reset forgets everything.
do {
    var a = KleptonThrowAssist.controller
    var t = 0.0, maxOut: Float = 0
    for i in 0..<60 {
        let v: Float = i < 30 ? 3 : 0.2
        maxOut = max(maxOut, simd_length(a.apply(linear: [v, 0, 0], angular: .zero, gripping: false, at: t).linear))
        t += dt
    }
    check(near(maxOut, 3), "an open hand's motion passes through unchanged")
    a.reset()
    let out = a.apply(linear: [0.1, 0, 0], angular: .zero, gripping: false, at: t).linear
    check(near(simd_length(out), 0.1), "reset clears history")
}

// Non-finite input passes through without poisoning the history.
do {
    var a = KleptonThrowAssist.controller
    let bad = a.apply(linear: [.nan, 0, 0], angular: .zero, gripping: true, at: 0).linear
    check(bad.x.isNaN, "non-finite input is returned as is")
    let (out, _) = swing(&a, peak: 2.0, release: 0.4, peakAgo: 0.1, start: 0.01)
    check(near(simd_length(out), 2.0, 0.05), "history unaffected by a non-finite sample")
}

print("\(checks - failures) throw-assist checks passed, \(failures) failed")
if failures > 0 { exit(1) }
