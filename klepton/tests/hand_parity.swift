// Parity for the hands profile refactor (Airlock Build 99): the same randomized hand trajectories through the mapper,
// the gesture stream, the pose filter, the velocity, the throw assist and the flick probe, written out bit for bit. It
// uses only API that Build 98's sources have, so tools/run_hand_tests.sh builds it four times and compares the outputs:
// against the pre-M0 commit's KleptonHandGestures.swift and KleptonHandPoseFilter.swift (the legacy constants), the
// current ones with default initializers, with `.alyx` passed explicitly (-D HAND_PARITY_PROFILE), and with the
// profile compiled from packages/alyx/hands.json (also -D KL_ALYX_LAUNCHER -D HAND_PARITY_GENERATED). Any difference
// in any output of any frame fails. Argument: the output file. Synthetic trajectories, not recorded hands.
//
// Airlock (Build 100), -D HAND_PARITY_CATCH (with the generated profile): the catch assist. The file is written by the
// packaged alyx profile as a session plays it with the assist switched off (airlock.catchAssist false), and must match
// the others bit for bit like any variant. Beside it, on the same inputs, runs the packaged profile with the assist on,
// wired as KleptonControllers wires it (KleptonCatchAssist on the off hand, the right being the weapon hand, opening
// KleptonHandGestureStream windows), and this run checks where the two differ: nothing before the episode's first
// assisted press; after it, the published controls only in the grip, and only while a grip the window pressed is held
// (from that press until the hold releases). The published pose and velocity read the grip (the pose filter's pinch
// latch and aim hold, the throw assist), so they may differ while such a hold lasts and for at most poseHorizon (0.3 s)
// after it, and nowhere else. It prints the windows, presses and differing frames, and exits 1 on any other difference.
import Foundation
import simd

@main enum HandParity {
    /// xorshift64*: fixed seed, same stream on every build.
    struct Rng {
        var s: UInt64
        mutating func next() -> UInt64 { s ^= s >> 12; s ^= s << 25; s ^= s >> 27; return s &* 2685821657736338717 }
        mutating func unit() -> Float { Float(next() >> 40) / Float(1 << 24) }
        mutating func range(_ a: Float, _ b: Float) -> Float { a + (b - a) * unit() }
        mutating func chance(_ p: Float) -> Bool { unit() < p }
        mutating func pick(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    }

    #if HAND_PARITY_PROFILE
    #if HAND_PARITY_GENERATED && HAND_PARITY_CATCH
    static let catchProfile = KleptonHandsProfile.packaged["alyx"]!
    static let profile = catchProfile.applyingCatchSwitch(false)
    #elseif HAND_PARITY_GENERATED
    static let profile = KleptonHandsProfile.packaged["alyx"]!
    #else
    static let profile = KleptonHandsProfile.alyx
    #endif
    static func makeStream(_ mode: KleptonHandTriggerMode) -> KleptonHandGestureStream { .init(triggerMode: mode, profile: profile) }
    static func makeMapper(_ mode: KleptonHandTriggerMode) -> KleptonHandGestures { .init(triggerMode: mode, profile: profile) }
    static func makeThrowAssist() -> KleptonThrowAssist { profile.throwAssist! }
    static func makePoseFilter() -> KleptonHandPoseFilter {
        var f = KleptonHandPoseFilter(); f.smoothing = profile.assists.poseFilter; return f
    }
    #if HAND_PARITY_CATCH
    static let variant = "packaged alyx, catch assist switched off"
    #else
    static let variant = "profile"
    #endif
    #else
    static func makeStream(_ mode: KleptonHandTriggerMode) -> KleptonHandGestureStream { .init(triggerMode: mode) }
    static func makeMapper(_ mode: KleptonHandTriggerMode) -> KleptonHandGestures { .init(triggerMode: mode) }
    static func makeThrowAssist() -> KleptonThrowAssist { .hand }
    static func makePoseFilter() -> KleptonHandPoseFilter { KleptonHandPoseFilter() }
    static let variant = "defaults"
    #endif

    static func bits(_ f: Float) -> String { String(f.bitPattern, radix: 16) }
    static func bits(_ d: Double) -> String { String(d.bitPattern, radix: 16) }
    static func bits(_ v: SIMD3<Float>) -> String { "\(bits(v.x)),\(bits(v.y)),\(bits(v.z))" }
    static func bits(_ q: simd_quatf) -> String { "\(bits(q.vector.x)),\(bits(q.vector.y)),\(bits(q.vector.z)),\(bits(q.vector.w))" }
    static func row(_ o: KleptonGestureOutput, _ hand: Int) -> String {
        "\(bits(o.trigger)) \(o.triggerClosing ? 1 : 0) \(o.triggerDiagnostic.rawValue) \(bits(o.grip)) "
            + "\(o.primary ? 1 : 0)\(o.secondary ? 1 : 0)\(o.menu ? 1 : 0)\(o.stickClick ? 1 : 0)\(o.stickTouched ? 1 : 0) "
            + "\(bits(o.stick.x)),\(bits(o.stick.y)) \(String(o.rawButtons(hand: hand), radix: 16)) "
            + "\(String(o.rawTouches(hand: hand), radix: 16))"
    }

    /// A hand in the canonical layout of hand_gestures.swift, shaped by the gesture parameters, then mirrored for the
    /// left hand, scaled, rotated and moved.
    struct Shape {
        var curl: [Float] = [0, 0, 0, 0]           // 0 open .. 1 tip at the metacarpal middle
        var thumbTarget: Int? = nil                // pinch: fingertip index
        var thumbGap: Float = 0.05                 // pinch distance (m, before scale)
        var palm: Float? = nil                     // thumb toward the palm centre, distance
        var stick: SIMD3<Float>? = nil             // thumb offset over the curled index (virtual stick)
        var drift = SIMD3<Float>.zero              // how far the thumb slides each frame on the stick
        var missing: Int = -1                      // a joint dropped this frame
        var nan = false
        var tracked = true
        var mask: UInt32? = nil
    }
    static let knuckles: [SIMD3<Float>] = [SIMD3(-0.025, 0.07, 0), SIMD3(0, 0.08, 0), SIMD3(0.02, 0.075, 0), SIMD3(0.04, 0.06, 0)]
    static func makeSample(_ s: Shape, hand: Int, scale: Float, rotation: simd_quatf, offset: SIMD3<Float>,
                       jitter: inout Rng) -> KleptonHandSample {
        func j() -> SIMD3<Float> { SIMD3(jitter.range(-1, 1), jitter.range(-1, 1), jitter.range(-1, 1)) * 0.0015 }
        var fingers = knuckles.enumerated().map { i, k -> KleptonFingerSample in
            let open = k + SIMD3(0, 0.08, 0), closed = (k * 0.5 + k) * 0.5 + SIMD3(0, 0, 0.012)
            let c = s.curl[i]
            let tip = open + (closed - open) * c + j()
            return .init(base: k * 0.5, knuckle: k, tip: tip, middle: k + (tip - k) * 0.4, distal: k + (tip - k) * 0.75)
        }
        var indexMiddle = knuckles[0] + (fingers[0].tip! - knuckles[0]) * 0.45
        var indexDistal = knuckles[0] + (fingers[0].tip! - knuckles[0]) * 0.75
        var thumb = SIMD3<Float>(-0.06, 0.04, 0) + j()
        if let t = s.thumbTarget {
            thumb = fingers[t].tip! + simd_normalize(SIMD3<Float>(-0.6, -0.2, 0.3)) * s.thumbGap + j() * 0.3
        } else if let d = s.palm {
            thumb = SIMD3<Float>(0, 0.04, 0) + SIMD3(-1, 0, 0.2) * d + j() * 0.3
        } else if let o = s.stick {
            indexMiddle = SIMD3(-0.025, 0.065, 0.03); indexDistal = SIMD3(-0.025, 0.055, 0.025)
            thumb = (indexMiddle + indexDistal) * 0.5 + SIMD3(0, 0, 0.01) + o
        }
        let wrist = SIMD3<Float>(0, 0, 0) + j() * 0.2
        func place(_ p: SIMD3<Float>?) -> SIMD3<Float>? {
            guard var p else { return nil }
            if hand == 0 { p.x = -p.x }
            return rotation.act(p * scale) + offset
        }
        fingers = fingers.map { .init(base: place($0.base), knuckle: place($0.knuckle), tip: place($0.tip),
                                     middle: place($0.middle), distal: place($0.distal)) }
        var out = KleptonHandSample(tracked: s.tracked, wrist: place(wrist), thumb: place(thumb),
                                    thumbBase: place(SIMD3(-0.02, 0.01, 0)), thumbKnuckle: place(SIMD3(-0.045, 0.03, 0)),
                                    indexMiddle: place(indexMiddle), indexDistal: place(indexDistal), fingers: fingers,
                                    trackedJointMask: s.mask)
        switch s.missing {
        case 0: out.thumb = nil
        case 1: out.fingers[1].tip = nil
        case 2: out.fingers[2].tip = nil
        case 3: out.fingers[3].tip = nil
        case 4: out.fingers[0].tip = nil
        case 5: out.indexMiddle = nil
        case 6: out.fingers[3].knuckle = nil
        case 7: out.wrist = nil
        default: break
        }
        if s.nan { out.thumb = SIMD3(.nan, 0, 0) }
        return out
    }

    /// The next gesture to hold for a while: open, a pinch near or across its thresholds, a grip, the stick fist, the
    /// thumb to the palm, or a mixture.
    static func gesture(_ r: inout Rng) -> Shape {
        var s = Shape()
        switch r.pick(9) {
        case 0, 1: break
        case 2, 3:
            s.thumbTarget = r.pick(4)
            let edges: [Float] = [0.0, 0.02, 0.025, 0.03, 0.045, 0.05, 0.055, 0.07]
            s.thumbGap = max(0, edges[r.pick(edges.count)] + r.range(-0.004, 0.004))
            if r.chance(0.3) { for i in 1...3 { s.curl[i] = r.range(0.5, 1) } }
        case 4:
            for i in 1...3 { s.curl[i] = r.range(0.4, 1) }
        case 5, 6:
            for i in 0...3 { s.curl[i] = r.range(0.85, 1) }
            s.stick = SIMD3(r.range(-0.01, 0.01), r.range(-0.01, 0.01), r.range(-0.002, 0.004))
            s.drift = SIMD3(r.range(-1, 1), r.range(-1, 1), 0) * 0.0012
        case 7:
            s.palm = r.range(0, 0.08)
        default:
            for i in 0...3 { s.curl[i] = r.unit() }
            if r.chance(0.5) { s.thumbTarget = r.pick(4); s.thumbGap = r.range(0, 0.08) }
        }
        return s
    }

    /// One run's control pose: the filter, the velocity, the throw assist and the flick probe, fed one frame's published
    /// controls. Returns the line's pose part and, when there was a pose, the velocity. `measure` and `finish` are its two
    /// halves, for a caller that acts between them as KleptonControllers does (the catch assist reads the measured velocity
    /// before the throw assist runs).
    struct PosePath {
        var filter = makePoseFilter(), motion = KleptonHandMotion(), thrower = makeThrowAssist(), flick = KleptonFlickProbe()
        typealias Measured = (pose: (position: SIMD3<Float>, orientation: simd_quatf),
                              v: (linear: SIMD3<Float>, angular: SIMD3<Float>, known: Bool))
        mutating func measure(_ o: KleptonGestureOutput, position: SIMD3<Float>, orientation: simd_quatf, now: Double,
                              context: UInt64, pull: (ready: Bool, hold: Bool)) -> Measured? {
            let pose = filter.update(position: position, orientation: orientation, pinchClosing: o.triggerClosing,
                                     gripping: o.grip > 0.5 || o.stickTouched, at: now, context: context,
                                     aimReady: pull.ready, aimHold: pull.hold)
            guard let pose else {
                motion.reset(); thrower.reset()
                return nil
            }
            let v = motion.update(position: pose.position, orientation: pose.orientation, at: now, context: context)
            return (pose, v)
        }
        mutating func finish(_ o: KleptonGestureOutput, _ m: Measured?, now: Double) -> String {
            guard let (pose, v) = m else { return " | p -" }
            let thrown = v.known ? thrower.apply(linear: v.linear, angular: v.angular, gripping: o.grip > 0.5, at: now)
                                 : (linear: v.linear, angular: v.angular)
            if !v.known { thrower.reset() }
            var line = " | p \(bits(pose.position)) \(bits(pose.orientation)) \(bits(filter.aimHeldFor))"
                + " | v \(bits(thrown.linear)) \(bits(thrown.angular)) \(v.known ? 1 : 0)"
            if let release = thrower.lastRelease {
                line += " t \(bits(release.speedAtRelease)) \(bits(release.assistedSpeed)) \(bits(release.peakAgo))"
            }
            if let lock = flick.update(locked: o.trigger >= 0.75 && o.grip < 0.5, linear: thrown.linear,
                                       angular: thrown.angular, tracked: v.known, at: now) {
                line += " f \(bits(lock.held)) \(bits(lock.fastest)) \(lock.frames)"
            }
            return line
        }
        mutating func frame(_ o: KleptonGestureOutput, position: SIMD3<Float>, orientation: simd_quatf, now: Double,
                            context: UInt64, pull: (ready: Bool, hold: Bool))
            -> (text: String, velocity: (linear: SIMD3<Float>, known: Bool)?) {
            let m = measure(o, position: position, orientation: orientation, now: now, context: context, pull: pull)
            return (finish(o, m, now: now), m.map { ($0.v.linear, $0.v.known) })
        }
    }

    #if HAND_PARITY_CATCH
    /// The catch run's tallies: windows by what opened them and how they ended, frames whose published controls differ
    /// (only ever in the grip of a hold a window pressed), frames where only the pose or velocity differs (only ever while
    /// such a hold lasts or within `poseHorizon` after it), and anything else that differs (a failure).
    struct CatchTally {
        var fist = 0, pinch = 0, assisted = 0, stockFirst = 0, sooner = 0, never = 0, expired = 0, otherEnds = 0
        var gripFrames = 0, poseFrames = 0, violations = 0
        /// The latest a pose- or velocity-only difference came after the assisted hold it follows (s).
        var poseLag = 0.0
        mutating func fail(_ why: String) {
            violations += 1
            if violations <= 5 { print("FAIL: \(why)") }
        }
        var summary: String {
            "\(fist + pinch) windows (\(fist) fist, \(pinch) pinch), \(assisted) assisted grips (\(sooner) before the stock "
                + "press, \(never) where it never came), \(stockFirst) stock first, \(expired) expired, \(otherEnds) replaced or "
                + "cancelled; the grip differs in \(gripFrames) frames, all in holds a window pressed; pose or velocity alone in "
                + "\(poseFrames), at most \(Int((poseLag * 1000).rounded())) ms after such a hold"
        }
    }
    /// How long after an assisted hold ends the pose path may still differ: the pose filter's pinch latch (0.12 s) and the
    /// throw assist's history (windowS 0.2 s) and boost (holdS 0.1 s) all read the grip, and KleptonHandMotion's
    /// half-and-half smoothing carries a velocity difference a few frames more. A flick-probe lock summary (" f ...")
    /// that started inside that span reports at the lock's end, so it is held to the horizon from the lock's start.
    static let poseHorizon = 0.3

    /// The catch-on run beside a catch-off one, wired as KleptonControllers wires it: the stream with the assist, its own
    /// pose path, and KleptonCatchAssist on the off hand (the right is the weapon hand: `game` without the shim's answer)
    /// reading the velocity before the throw assist, never on a frame whose controls were reset, told whether the grip is
    /// a window's press, and opening windows at the observation's time. Each frame repeats the off run's stream operations
    /// on the same inputs, then compares the two runs' lines.
    struct CatchRun {
        var stream: KleptonHandGestureStream
        var pose = PosePath()
        var detector: KleptonCatchAssist
        let serves: Bool
        var assistedYet = false
        /// When the latest assisted hold was last seen held, and when the current pinch lock (the flick probe's) began.
        var assistedSeen: Double?
        var lockFrom: Double?
        init(mode: KleptonHandTriggerMode, hand: Int) {
            let config = catchProfile.assists.catch!
            stream = .init(triggerMode: mode, profile: catchProfile)
            detector = KleptonCatchAssist(config)
            serves = config.serves(hand: hand, weaponHand: 1, gunCurl: true)
        }
        struct Ops { var togglePinch = false, resetControls = false, resetSelection = false, disarm = false }
        /// `off`: the catch-off run's published controls, stream and line this frame; `lineStart` and `middle` frame the
        /// line as that run built it ("<frame> s", and the mapper's part or nothing).
        mutating func frame(_ ops: Ops, sample: KleptonHandSample, hand: Int, observed: Double, now: Double, poseTracked: Bool,
                            slide: KleptonSlideActionAvailability?, suppressed: Bool, position: SIMD3<Float>,
                            orientation: simd_quatf, context: UInt64, pull: (ready: Bool, hold: Bool),
                            off: (out: KleptonGestureOutput, stream: KleptonHandGestureStream, line: String),
                            lineStart: String, middle: String, at place: String, tally: inout CatchTally) {
            if ops.togglePinch { stream.inventoryPinch.toggle() }
            if ops.resetControls { stream.resetControls(at: now) }
            if ops.resetSelection { stream.resetSelection(at: now) }
            if ops.disarm { stream.disarmStick() }
            let o = stream.update(sample, hand: hand, observedAt: observed, now: now, poseTracked: poseTracked,
                                  slideAction: slide, stickSuppressed: suppressed)
            let reset = stream.takeControlsReset()
            let measured = pose.measure(o, position: position, orientation: orientation, now: now, context: context, pull: pull)
            if serves && stream.hasCurrentPose && !reset, let m = measured {
                if let opening = detector.update(grip: o.grip > 0.5, trigger: o.trigger >= 0.75,
                                                 assisted: stream.gripAssisted, linear: m.v.linear, known: m.v.known,
                                                 position: m.pose.position, at: observed) {
                    stream.openCatchWindow(opening, at: observed)
                    if stream.catchWindow != nil { if opening.source == .fist { tally.fist += 1 } else { tally.pinch += 1 } }
                }
                if let held = detector.assistedRelease, held < KleptonCatchWindow.minAssistedHold { pose.thrower.forgetGrip() }
            } else { detector.reset() }
            let tailText = pose.finish(o, measured, now: now)
            for w in stream.takeCatchReports() {
                switch w.end {
                case .assisted?:
                    tally.assisted += 1
                    if w.stockAt != nil { tally.sooner += 1 } else if w.stockSettled { tally.never += 1 }
                case .stock?: tally.stockFirst += 1
                case .expired?: tally.expired += 1
                default: tally.otherEnds += 1
                }
            }
            if stream.gripAssisted { assistedYet = true; assistedSeen = now }
            let locked = o.trigger >= 0.75 && o.grip < 0.5
            if !locked { lockFrom = nil } else if lockFrom == nil { lockFrom = now }
            let line = "\(lineStart) \(row(o, hand)) \(stream.handScale.bitPattern) \(stream.selectedPinchFinger ?? -1) "
                + "\(stream.hasCurrentPose ? 1 : 0)" + middle + tailText
            guard line != off.line else { return }
            var a = off.out, b = o
            a.grip = 0; b.grip = 0
            if !assistedYet { tally.fail("\(place): the catch run differs before any assisted press") }
            else if row(off.out, hand) != row(o, hand) {
                if !stream.gripAssisted { tally.fail("\(place): the controls differ outside a hold the window pressed") }
                else if row(a, hand) != row(b, hand) { tally.fail("\(place): a control other than the grip differs") }
                else { tally.gripFrames += 1 }
            } else if off.stream.handScale != stream.handScale || off.stream.selectedPinchFinger != stream.selectedPinchFinger
                        || off.stream.hasCurrentPose != stream.hasCurrentPose {
                tally.fail("\(place): the stream's state differs")
            } else {
                // The pose path follows the grip: only during an assisted hold or within poseHorizon after it (a flick
                // lock's summary: from the lock's start).
                let lag = stream.gripAssisted ? 0 : now - (assistedSeen ?? -.infinity)
                let summaryOnly = Self.withoutFlick(line) == Self.withoutFlick(off.line)
                let since = summaryOnly ? (lockFrom.map { $0 - (assistedSeen ?? -.infinity) } ?? lag) : lag
                if since > poseHorizon {
                    tally.fail("\(place): the pose or velocity differs \(Int((since * 1000).rounded())) ms after the last "
                               + "assisted hold")
                } else { tally.poseFrames += 1; tally.poseLag = max(tally.poseLag, since) }
            }
        }
        static func withoutFlick(_ line: String) -> Substring {
            line.range(of: " f ").map { line[..<$0.lowerBound] } ?? Substring(line)
        }
    }

    /// Catch-shaped trajectories for that comparison alone (not written, so not part of the parity file): the off hand
    /// opens, locks with a fist or an index pinch and flicks at the lock's end, lets go, then closes part-way or fully,
    /// with the main loop's missing joints, duplicate and stale observations, gaps and resets at a tenth of its rates.
    static func catchEpisodes(_ tally: inout CatchTally) {
        var r = Rng(s: 0x2545_F491_4F6C_DD1D), jitter = Rng(s: 0x1405_7B7E_F767_814F)
        for episode in 0..<200 {
            let hand = 0, mode: KleptonHandTriggerMode = .pinch
            let scale = r.range(0.75, 1.3)
            let rotation = simd_quatf(angle: r.range(0, 6.2), axis: simd_normalize(SIMD3(r.range(-1, 1), r.range(-1, 1), 0.5)))
            let offset = SIMD3(r.range(-1, 1), r.range(0.8, 1.6), r.range(-1, 1))
            var off = KleptonHandGestureStream(triggerMode: mode, profile: profile), offPose = PosePath()
            var on = CatchRun(mode: mode, hand: hand)
            var now = 5000.0 + Double(episode) * 10, observed = now
            var position = offset, orientation = rotation
            var phase = 0, left = 0, shape = Shape(), flick = SIMD3<Float>.zero
            var closeTo = [Float](repeating: 0, count: 4), closeRate: Float = 0
            for f in 0..<400 {
                if left <= 0 {
                    // open -> lock -> let go -> close -> open ...
                    phase = (phase + 1) % 4
                    let before = shape.curl
                    shape = Shape()
                    switch phase {
                    case 0: left = 8 + r.pick(30); for i in 1...3 { shape.curl[i] = r.range(0, 0.3) }
                    case 1:
                        left = 8 + r.pick(70)
                        if r.chance(0.7) { for i in 1...3 { shape.curl[i] = r.range(0.85, 1) } }
                        else { shape.thumbTarget = 0; shape.thumbGap = r.range(0, 0.015) }
                        flick = simd_normalize(SIMD3(r.range(-1, 1), r.range(-1, 1), r.range(-1, 1))) * r.range(0.005, 0.05)
                    case 2: left = 4 + r.pick(40); for i in 1...3 { shape.curl[i] = r.range(0, 0.3) }
                    default:
                        // The close rises from the open hand at 3-12 curl/s (a third of them at once), to anywhere from
                        // part-way to a fist.
                        left = 4 + r.pick(120)
                        let c = r.range(0.4, 1)
                        for i in 1...3 { closeTo[i] = min(1, max(0, c + r.range(-0.1, 0.1))); shape.curl[i] = before[i] }
                        closeRate = r.chance(0.3) ? 1000 : r.range(3, 12)
                    }
                }
                if phase == 3 { for i in 1...3 { shape.curl[i] = min(closeTo[i], shape.curl[i] + closeRate / 90) } }
                left -= 1
                var s = shape
                s.missing = r.chance(0.01) ? 1 + r.pick(3) : -1
                s.tracked = !r.chance(0.001)
                now += 1.0 / 90 + Double(r.range(-0.002, 0.002))
                switch r.pick(1000) {
                case 0..<20: break                                 // a repeated observation
                case 20: observed = now - 0.2                      // stale
                case 21: now += 0.3; observed = now                // a gap
                default: observed = now - Double(r.range(0, 0.012))
                }
                var ops = CatchRun.Ops()
                ops.resetControls = r.chance(0.001); ops.resetSelection = r.chance(0.001); ops.disarm = r.chance(0.001)
                if ops.resetControls { off.resetControls(at: now) }
                if ops.resetSelection { off.resetSelection(at: now) }
                if ops.disarm { off.disarmStick() }
                let sample = makeSample(s, hand: hand, scale: scale, rotation: rotation, offset: offset, jitter: &jitter)
                let o = off.update(sample, hand: hand, observedAt: observed, now: now, poseTracked: true)
                // The hand drifts, and flicks through the last eight frames of a lock.
                position += (phase == 1 && left < 8 ? flick : SIMD3(r.range(-1, 1), r.range(-1, 1), r.range(-1, 1)) * 0.004)
                let context = UInt64(episode)
                let pull = (ready: false, hold: false)
                let line = "\(f) s \(row(o, hand)) \(off.handScale.bitPattern) \(off.selectedPinchFinger ?? -1) "
                    + "\(off.hasCurrentPose ? 1 : 0)"
                    + offPose.frame(o, position: position, orientation: orientation, now: now, context: context, pull: pull).text
                on.frame(ops, sample: sample, hand: hand, observed: observed, now: now, poseTracked: true, slide: nil,
                         suppressed: false, position: position, orientation: orientation, context: context, pull: pull,
                         off: (o, off, line), lineStart: "\(f) s", middle: "", at: "catch episode \(episode) frame \(f)",
                         tally: &tally)
            }
        }
    }
    #endif

    static func main() throws {
        guard CommandLine.arguments.count == 2 else { print("usage: hand_parity <output file>"); exit(2) }
        var r = Rng(s: 0x9E37_79B9_7F4A_7C15), jitter = Rng(s: 0xD1B5_4A32_D192_ED03)
        var out: [String] = []
        out.reserveCapacity(200_000)
        var frames = 0
        #if HAND_PARITY_CATCH
        var tally = CatchTally()
        #endif
        for episode in 0..<240 {
            let hand = episode % 2
            let mode: KleptonHandTriggerMode = episode % 7 == 3 ? .indexCurl : .pinch
            let scale = r.range(0.7, 1.4)
            let rotation = simd_quatf(angle: r.range(0, 6.2), axis: simd_normalize(SIMD3(r.range(-1, 1), r.range(-1, 1), 0.5)))
            let offset = SIMD3(r.range(-1, 1), r.range(0.8, 1.6), r.range(-1, 1))
            var stream = makeStream(mode), mapper = makeMapper(mode)
            var poseA = PosePath()
            var aim = KleptonAimPull()
            #if HAND_PARITY_CATCH
            var catchRun = CatchRun(mode: mode, hand: hand)
            #endif
            var now = 10.0 + Double(episode), observed = now
            var shape = gesture(&r), hold = 5 + r.pick(25)
            var slide: KleptonSlideActionAvailability? = nil, suppressed = false
            var position = offset, orientation = rotation
            out.append("episode \(episode) hand \(hand) mode \(mode.rawValue) scale \(bits(scale))")
            for f in 0..<300 {
                frames += 1
                hold -= 1
                if hold <= 0 { shape = gesture(&r); hold = 5 + r.pick(40) }
                if let o = shape.stick { shape.stick = o + shape.drift }
                var s = shape
                s.missing = r.chance(0.03) ? r.pick(8) : -1
                s.nan = r.chance(0.003)
                s.tracked = !r.chance(0.005)
                s.mask = r.chance(0.2) ? nil : (r.chance(0.8) ? 0x03ff_fffe : UInt32(r.next() & 0x03ff_fffe))
                // Clocks: mostly fresh observations at 90 Hz, then duplicates, stale ones, gaps and reversals.
                let step = 1.0 / 90 + Double(r.range(-0.002, 0.002))
                now += step
                switch r.pick(300) {
                case 0..<12: break                                 // a repeated observation
                case 12..<15: observed = now - 0.2                 // stale
                case 15: observed -= 0.03                          // older than the last
                case 16: now += 0.3; observed = now                // a gap
                case 17: observed = now + 0.05                     // from the future
                default: observed = now - Double(r.range(0, 0.012))
                }
                if r.chance(0.04) { slide = r.chance(0.5) ? nil : .init(available: r.chance(0.6), epoch: UInt64(r.pick(4))) }
                if r.chance(0.03) { suppressed.toggle() }
                let togglePinch = r.chance(0.02), resetControls = r.chance(0.01), resetSelection = r.chance(0.01)
                let disarm = r.chance(0.01)
                if togglePinch { stream.inventoryPinch.toggle(); mapper.inventoryPinch = stream.inventoryPinch }
                if resetControls { stream.resetControls(at: now) }
                if resetSelection { stream.resetSelection(at: now) }
                if disarm { stream.disarmStick() }
                let sample = makeSample(s, hand: hand, scale: scale, rotation: rotation, offset: offset, jitter: &jitter)
                let poseTracked = !r.chance(0.005)
                let o = stream.update(sample, hand: hand, observedAt: observed, now: now, poseTracked: poseTracked,
                                      slideAction: slide, stickSuppressed: suppressed)
                // The mapper on its own clock, with its context switches and grip expiry.
                if r.chance(0.02) { mapper.setSlideActionAvailability(slide) }
                if r.chance(0.02) { mapper.setStickSuppressed(suppressed) }
                if r.chance(0.01) { mapper.resetSelection() }
                if r.chance(0.01) { mapper.reset() }
                mapper.expireUncertainGrip(at: observed)
                let m = mapper.update(sample, hand: hand, at: observed, slideNeutralObservation: r.chance(0.9),
                                      stickNeutralObservation: r.chance(0.9))
                // The control pose: a random walk with snaps, through the filter, the velocity and the assists.
                position += SIMD3(r.range(-1, 1), r.range(-1, 1), r.range(-1, 1)) * (r.chance(0.1) ? 0.04 : 0.006)
                orientation = simd_normalize(orientation * simd_quatf(angle: r.range(-0.08, 0.08), axis: SIMD3(0, 1, 0)))
                var tracked = position
                if r.chance(0.003) { tracked.x = .nan }
                let armed = r.chance(0.3)
                let pull = aim.update(posture: armed || r.chance(0.2), armed: armed, pressed: r.chance(0.2),
                                      amount: r.unit(), at: observed)
                let context = UInt64(episode * 10 + (f > 150 ? 1 : 0))
                let mapperPart = " | m \(row(m, hand)) \(mapper.handScale.bitPattern) "
                    + "\(mapper.selectedPinchFinger ?? -1) | a \(pull.ready ? 1 : 0)\(pull.hold ? 1 : 0)"
                let line = "\(f) s \(row(o, hand)) \(stream.handScale.bitPattern) \(stream.selectedPinchFinger ?? -1) "
                    + "\(stream.hasCurrentPose ? 1 : 0)" + mapperPart
                    + poseA.frame(o, position: tracked, orientation: orientation, now: now, context: context, pull: pull).text
                out.append(line)
                #if HAND_PARITY_CATCH
                catchRun.frame(.init(togglePinch: togglePinch, resetControls: resetControls, resetSelection: resetSelection,
                                     disarm: disarm), sample: sample, hand: hand, observed: observed, now: now,
                               poseTracked: poseTracked, slide: slide, suppressed: suppressed, position: tracked,
                               orientation: orientation, context: context, pull: pull, off: (o, stream, line),
                               lineStart: "\(f) s", middle: mapperPart, at: "episode \(episode) frame \(f)", tally: &tally)
                #endif
            }
        }
        try (out.joined(separator: "\n") + "\n").write(toFile: CommandLine.arguments[1], atomically: true, encoding: .utf8)
        print("\(frames) frames of 240 synthetic hand trajectories written (\(variant)); compare the files bit for bit.")
        #if HAND_PARITY_CATCH
        var shaped = CatchTally()
        catchEpisodes(&shaped)
        print("catch assist on, random trajectories: \(tally.summary)")
        print("catch assist on, 200 catch-shaped trajectories: \(shaped.summary)")
        let violations = tally.violations + shaped.violations
        if violations > 0 || shaped.assisted < 50 || shaped.never == 0 || shaped.sooner == 0 || shaped.expired == 0 {
            print("FAIL: \(violations) differences outside the holds a catch window pressed, or too few windows to show it")
            exit(1)
        }
        #endif
    }
}
