// Host checks for KleptonFlickProbe (visionos/Sources/KleptonHandGestures.swift, between its "Flick probe" marks).
// Run from klepton/ (top-level code, so it compiles as main.swift):
//   mkdir -p build/fp && { echo 'import Foundation; import simd'; sed -n '/Flick probe (begin)/,/Flick probe (end)/p' \
//     visionos/Sources/KleptonHandGestures.swift; } > build/fp/probe.swift && cp tests/flick_probe_tests.swift \
//     build/fp/main.swift && xcrun swiftc -O build/fp/probe.swift build/fp/main.swift -o build/fp/run && build/fp/run
import Foundation
import simd

var failures = 0, checks = 0
func check(_ ok: Bool, _ what: String) {
    checks += 1
    if !ok { failures += 1; print("FAIL \(what)") }
}
let still = SIMD3<Float>(0, 0, 0)

for hz in [60.0, 90.0] {
    let dt = 1 / hz
    var probe = KleptonFlickProbe(), t = 10.0
    func frame(_ locked: Bool, _ v: SIMD3<Float> = still, _ w: SIMD3<Float> = still, tracked: Bool = true)
        -> KleptonFlickProbe.Lock? {
        t += dt
        return probe.update(locked: locked, linear: v, angular: w, tracked: tracked, at: t)
    }

    // Aim for 0.3 s, flick back for 0.1 s (peak 2.5 m/s, 9 rad/s), hold 0.1 s, let go.
    var report: KleptonFlickProbe.Lock?
    for _ in 0..<Int(0.3 * hz) { report = frame(true, SIMD3(0, 0, 0.1)) ?? report }
    check(report == nil, "nothing is reported while the lock is held")
    let flick = Int(0.1 * hz) | 1   // odd, so one sample lands on the peak
    for i in 0..<flick {
        let k = Float(sin(Double.pi * Double(i) / Double(flick - 1)))
        report = frame(true, SIMD3(0, 1.5, 2.0) * k, SIMD3(9, 0, 0) * k) ?? report
    }
    for _ in 0..<Int(0.1 * hz) { report = frame(true) ?? report }
    report = frame(false) ?? report
    guard let lock = report else { check(false, "a lock is reported when it ends (\(hz) Hz)"); continue }
    check(abs(lock.fastest - 2.5) < 0.05, "fastest is the flick's peak (\(lock.fastest), \(hz) Hz)")
    check(abs(lock.spin - 9) < 0.2, "spin is the flick's peak (\(lock.spin))")
    check(lock.fastestAfter > 0.3 && lock.fastestAfter < 0.42, "the peak's time into the lock (\(lock.fastestAfter))")
    check(abs(lock.held - 0.5) < 2 * dt, "the lock's length (\(lock.held))")
    check(lock.lostFrames == 0 && lock.frames == Int(0.3 * hz) + flick + Int(0.1 * hz), "frames counted")
    check(frame(false) == nil, "reported once")

    // A tap is not a lock.
    _ = frame(true); _ = frame(true)
    check(frame(false) == nil, "a tap shorter than minLock is not reported")

    // Tracking lost mid-flick: the lost frames are counted, and their (zero) velocities don't count as slow.
    for _ in 0..<Int(0.2 * hz) { _ = frame(true, SIMD3(0, 0.5, 0)) }
    for _ in 0..<5 { _ = frame(true, tracked: false) }
    for _ in 0..<Int(0.1 * hz) { _ = frame(true, SIMD3(0, 1.0, 0)) }
    let lostLock = frame(false)
    check(lostLock?.lostFrames == 5, "lost frames counted (\(String(describing: lostLock?.lostFrames)))")
    check(lostLock.map { abs($0.fastest - 1.0) < 0.01 } == true, "tracked frames still give the peak")

    // Non-finite velocities are ignored, not reported as a huge flick.
    for _ in 0..<Int(0.2 * hz) { _ = frame(true, SIMD3(.nan, 0, 0), SIMD3(.infinity, 0, 0)) }
    let bad = frame(false)
    check(bad.map { $0.fastest == 0 && $0.spin == 0 } == true, "non-finite samples don't count")

    probe.reset()
    _ = frame(true); probe.reset()
    check(frame(false) == nil, "reset forgets an open lock")
}

print("\(checks - failures) flick-probe checks passed, \(failures) failed")
if failures > 0 { exit(1) }
