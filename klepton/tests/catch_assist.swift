// Host checks for the catch assist (Airlock Build 100): KleptonCatchAssist, KleptonCatchWindow and the grip path's window
// in KleptonHandGestures (visionos/Sources/KleptonHandGestures.swift), driven the way KleptonControllers.updateBareHands
// drives them: the gesture stream first, then, on a hand the profile's `hands` serves, the detector on the published grip,
// trigger, the hand's velocity and the head, which opens the window from the next observation, then the throw assist.
// The review() cases are the Build 100 review's scenarios (S2-S7 and the rest). Compile with the generated profiles and
// KL_ALYX_LAUNCHER (tools/run_hand_tests.sh does), from klepton/:
//   xcrun swiftc -O -parse-as-library -D KL_ALYX_LAUNCHER -D KL_PEW_SUPPORT_TESTING visionos/Sources/KleptonHandJoints.swift \
//     visionos/Sources/KleptonHandGestures.swift visionos/Sources/KleptonPewPew.swift visionos/Sources/KleptonPewRearm.swift \
//     visionos/Sources/KleptonFireDeliveryPolicy.swift visionos/Sources/KleptonHandPoseFilter.swift \
//     ../launcher/App/AlyxLauncher/HandsProfiles.generated.swift tests/catch_assist.swift -o build/ca && build/ca
// Scripted hands at 90 Hz with exact grip values (a 70 mm palm, so the mapper's hand scale is 1). Not a headset test:
// whether the game catches on these presses is for a session to show.
import Foundation
import simd

@main enum CatchAssistTests {
    static var checks = 0, failures = 0
    static func check(_ ok: Bool, _ what: String) {
        checks += 1
        if !ok { failures += 1; print("FAIL: \(what)") }
    }
    typealias Profile = KleptonHandsProfile
    static let dt = 1.0 / 90

    /// A hand whose middle, ring and little fingers are curled by `curls` (the grip value is their mean), with the index
    /// open, and the thumb clear of every fingertip or, for `pinch`, on the index tip (the trigger). `hidden` drops those
    /// fingers' tips. Left hands are mirrored.
    static let knuckles: [SIMD3<Float>] = [SIMD3(-0.035, 0.07, 0), SIMD3(0, 0.08, 0), SIMD3(0.02, 0.075, 0), SIMD3(0.035, 0.07, 0)]
    static func hand(_ side: Int, _ curls: [Float], pinch: Bool = false, hidden: Int? = nil,
                     alsoHidden: Int? = nil) -> KleptonHandSample {
        var fingers = knuckles.enumerated().map { i, k -> KleptonFingerSample in
            let curl: Float = i == 0 ? 0 : curls[i - 1]
            return .init(base: k * 0.5, knuckle: k, tip: k * 0.75 + SIMD3(0, 0.07 - curl * 0.045, 0))
        }
        for h in [hidden, alsoHidden].compactMap({ $0 }) { fingers[h].tip = nil }
        let thumb = pinch ? fingers[0].tip! : SIMD3<Float>(-0.06, 0.04, 0)
        func m(_ p: SIMD3<Float>?) -> SIMD3<Float>? { p.map { side == 0 ? SIMD3(-$0.x, $0.y, $0.z) : $0 } }
        return .init(tracked: true, wrist: .zero, thumb: m(thumb), thumbBase: m(SIMD3(-0.02, 0.01, 0)),
                     thumbKnuckle: m(SIMD3(-0.045, 0.03, 0)), indexMiddle: m(SIMD3(-0.035, 0.1, 0)),
                     indexDistal: m(SIMD3(-0.035, 0.12, 0)),
                     fingers: fingers.map { .init(base: m($0.base), knuckle: m($0.knuckle), tip: m($0.tip)) })
    }
    static func grip(_ side: Int, _ value: Float, hidden: Int? = nil) -> KleptonHandSample {
        hand(side, [value, value, value], hidden: hidden)
    }

    /// One hand as KleptonControllers runs it: the stream; then, on a hand the assist serves with a current pose and no
    /// controls reset this frame, the detector on what the stream published (with whether the grip is a window's press),
    /// opening the window at that observation; then the throw assist, told to forget a window's grip dropped under
    /// minAssistedHold. Finished windows, near misses and boosted releases are collected. Velocities are the hand's own
    /// (up at `speed`, or `velocity`), or with `posePath` the ones KleptonHandPoseFilter and KleptonHandMotion measure
    /// on a hand moved by them.
    struct Rig {
        var stream: KleptonHandGestureStream
        var assist: KleptonCatchAssist?
        var thrower: KleptonThrowAssist
        let profile: Profile
        let side: Int, weaponHand: Int, gunCurl: Bool
        var t = 10.0
        var reports: [KleptonCatchWindow] = []
        var openings: [KleptonCatchAssist.Opening] = []
        var misses: [KleptonCatchAssist.Miss] = []
        var boosts: [KleptonThrowAssist.Release] = []
        var assistedReleases: [Double] = []
        /// Where the hand is, and the head (nil: no head pose), in the velocities' space.
        var position = SIMD3<Float>(0.2, 1.1, -0.3)
        var head: SIMD3<Float>?
        var posePath: (filter: KleptonHandPoseFilter, motion: KleptonHandMotion)?
        /// The speeds the detector read, with their times.
        var measured: [(t: Double, v: Float)] = []
        init(_ profile: Profile, side: Int = 0, weaponHand: Int = 1, gunCurl: Bool = true) {
            stream = .init(triggerMode: .pinch, profile: profile)
            assist = profile.assists.catch.map { KleptonCatchAssist($0) }
            let c = profile.assists.throw!
            thrower = .init(window: c.windowS, hold: c.holdS, minPeak: c.minPeak, minGain: c.minGain)
            self.profile = profile; self.side = side; self.weaponHand = weaponHand; self.gunCurl = gunCurl
        }
        var serves: Bool { profile.assists.catch?.serves(hand: side, weaponHand: weaponHand, gunCurl: gunCurl) == true }
        @discardableResult
        mutating func step(_ s: KleptonHandSample, speed: Float = 0, velocity: SIMD3<Float>? = nil,
                           tracked: Bool = true) -> KleptonGestureOutput {
            t += CatchAssistTests.dt
            let out = stream.update(s, hand: side, observedAt: t, now: t, poseTracked: tracked)
            let reset = stream.takeControlsReset()
            var v = velocity ?? SIMD3(0, speed, 0), known = true
            if var path = posePath {
                position += v * Float(CatchAssistTests.dt)
                if let pose = path.filter.update(position: position, orientation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
                                                 pinchClosing: out.triggerClosing, gripping: out.grip > 0.5, at: t) {
                    let m = path.motion.update(position: pose.position, orientation: pose.orientation, at: t)
                    v = m.linear; known = m.known
                } else { path.motion.reset(); v = .zero; known = false }
                posePath = path
            }
            if known { measured.append((t, simd_length(v))) }
            if serves && stream.hasCurrentPose && !reset, var a = assist {
                if let o = a.update(grip: out.grip > 0.5, trigger: out.trigger >= 0.75, assisted: stream.gripAssisted,
                                    linear: v, known: known, position: position, head: head, at: t) {
                    stream.openCatchWindow(o, at: t); openings.append(o)
                }
                if let m = a.miss { misses.append(m) }
                if let held = a.assistedRelease {
                    assistedReleases.append(held)
                    if held < KleptonCatchWindow.minAssistedHold { thrower.forgetGrip() }
                }
                assist = a
            } else {
                assist?.reset()
                if !serves { stream.cancelCatchWindow(.role) }
            }
            if known {
                _ = thrower.apply(linear: v, angular: .zero, gripping: out.grip > 0.5, at: t)
                if let r = thrower.lastRelease, r.assistedSpeed > r.speedAtRelease + 0.01 { boosts.append(r) }
            } else { thrower.reset() }
            reports += stream.takeCatchReports()
            return out
        }
        mutating func hold(_ s: KleptonHandSample, _ seconds: Double, speed: Float = 0) -> [KleptonGestureOutput] {
            (0..<Int((seconds * 90).rounded())).map { _ in step(s, speed: speed) }
        }
        /// The grip value rising from `from` to `to` at `rate` per second (a real close takes 0.1-0.2 s), then held
        /// `then` s; with `hidden`, that finger's tip is missing throughout.
        mutating func close(from: Float = 0, to: Float, rate: Float = 6, then: Double = 0.2, hidden: Int? = nil,
                            speed: Float = 0) -> [KleptonGestureOutput] {
            var outs: [KleptonGestureOutput] = [], v = from
            let side = self.side
            let at = { (v: Float) in CatchAssistTests.hand(side, [v, v, v], hidden: hidden) }
            while v < to {
                v = min(to, v + rate * Float(CatchAssistTests.dt))
                outs.append(step(at(v), speed: speed))
            }
            return outs + (0..<Int((then * 90).rounded())).map { _ in step(at(to), speed: speed) }
        }
        /// A gravity-glove pull locked with a fist: the hand open for 0.3 s, a fist for `fist` s whose last 0.1 s moves
        /// at `peak` m/s (up, or `direction`), then the hand opens. Returns the release frame's output (the frame a window
        /// opens on).
        @discardableResult
        mutating func fistPull(fist: Double = 0.3, peak: Float = 2.5, direction: SIMD3<Float> = SIMD3(0, 1, 0))
            -> KleptonGestureOutput {
            _ = hold(CatchAssistTests.grip(side, 0), 0.3)
            let frames = Int((fist * 90).rounded())
            for i in 0..<frames {
                step(CatchAssistTests.grip(side, 0.95), velocity: direction * (i >= frames - 9 ? peak : 0.2))
            }
            return step(CatchAssistTests.grip(side, 0), velocity: direction * 1.0)
        }
        /// The same pull locked with an index pinch (the trigger) and no grip.
        @discardableResult
        mutating func pinchPull(lock: Double = 0.3, peak: Float = 1.5, endInFist: Bool = false) -> KleptonGestureOutput {
            _ = hold(CatchAssistTests.grip(side, 0), 0.3)
            let frames = Int((lock * 90).rounded())
            for i in 0..<frames {
                step(CatchAssistTests.hand(side, [0, 0, 0], pinch: true), speed: i >= frames - 9 ? peak : 0.2)
            }
            if endInFist { return step(CatchAssistTests.hand(side, [0.95, 0.95, 0.95], pinch: true), speed: 0.2) }
            return step(CatchAssistTests.grip(side, 0), speed: 0.5)
        }
        /// Frames until the grip is published (nil: never), over `seconds` of `s`.
        mutating func framesToGrip(_ s: KleptonHandSample, _ seconds: Double) -> Int? {
            hold(s, seconds).firstIndex { $0.grip == 1 }
        }
    }
    static func firstGrip(_ outs: [KleptonGestureOutput]) -> Int? { outs.firstIndex { $0.grip == 1 } }

    static let alyx = Profile.alyx
    static var noCatch: Profile { var p = Profile.alyx; p.assists.catch = nil; return p }

    // MARK: Opening

    static func opening() {
        // A fast fist let go opens a window on the off hand, at the release's observation.
        var r = Rig(alyx)
        let release = r.fistPull()
        check(release.grip == 0, "the fist's release publishes no grip")
        check(r.openings.count == 1 && r.openings.first?.source == .fist, "a fast fist let go opens one window")
        if let o = r.openings.first {
            check(o.peak == 2.5 && o.lockHeld > 0.2 && o.lockHeld < 0.3, "it carries the fist's peak and hold (\(o.lockHeld) s)")
            check(o.up == 1 && o.towardHead == nil, "and the peak's direction: up, no head pose")
        }
        check(r.stream.catchWindow?.opened == r.t && r.stream.catchWindow.map { abs($0.until - r.t - 0.8) < 1e-9 } == true,
              "the window opens at the release and lasts windowS (0.8 s)")
        // Nothing opens while the fist is held.
        var held = Rig(alyx)
        _ = held.hold(grip(0, 0), 0.3)
        for _ in 0..<27 { held.step(grip(0, 0.95), speed: 3) }
        check(held.openings.isEmpty && held.stream.catchWindow == nil, "no window while the lock is held")
        // A pinch lock (the trigger without the grip) let go after a fast hand.
        var p = Rig(alyx)
        p.pinchPull()
        check(p.openings.count == 1 && p.openings.first?.source == .pinch && p.openings.first?.peak == 1.5
              && p.stream.catchWindow != nil, "a fast pinch lock let go opens a window")
        // What does not open one, and which of those are logged as near misses.
        var slow = Rig(alyx); slow.fistPull(peak: 1.0)
        check(slow.openings.isEmpty && slow.misses.map(\.why) == [.slow],
              "a fist let go after a slow hand (1.0 m/s, under minPeak 1.4) opens none: a near miss (slow)")
        var long = Rig(alyx); long.fistPull(fist: 1.0)
        check(long.openings.isEmpty && long.misses.isEmpty, "a fist held 1 s (over maxFistS 0.7: a real hold, a climb) opens none")
        var short = Rig(alyx); short.pinchPull(lock: 0.1)
        check(short.openings.isEmpty && short.misses.isEmpty, "a pinch tap opens none")
        var slowPinch = Rig(alyx); slowPinch.pinchPull(peak: 1.2)
        check(slowPinch.openings.isEmpty && slowPinch.misses.map(\.why) == [.slow],
              "a pinch at 1.2 m/s (under minPinchPeak 1.4) opens none")
        var fisted = Rig(alyx); fisted.pinchPull(endInFist: true)
        _ = fisted.hold(hand(0, [0.95, 0.95, 0.95], pinch: true), 1.0)
        fisted.step(grip(0, 0))
        check(fisted.openings.isEmpty, "a pinch lock that closes into a fist opens none (a held grip means no window)")
        // A held grip is never given a window, whatever asks.
        var grab = Rig(alyx)
        _ = grab.hold(grip(0, 0), 0.3); _ = grab.hold(grip(0, 0.95), 0.5)
        grab.stream.openCatchWindow(.init(source: .fist, lockHeld: 0.2, peak: 3), at: grab.t)
        check(grab.stream.catchWindow == nil, "openCatchWindow on a held grip opens nothing")
        // Without the profile's catch assist nothing opens at all.
        var off = Rig(noCatch)
        off.fistPull()
        off.stream.openCatchWindow(.init(source: .fist, lockHeld: 0.2, peak: 3), at: off.t)
        check(off.assist == nil && off.stream.catchWindow == nil, "a profile without assists.catch has no window")
    }

    // MARK: Inside and outside the window

    static func pressing() {
        // A close to 0.7 at 6/s (past closeCurl 0.55, short of the stock 0.75) grips inside the window while it moves.
        var r = Rig(alyx), stock = Rig(noCatch)
        r.fistPull(); stock.fistPull()
        _ = r.hold(grip(0, 0), 0.2); _ = stock.hold(grip(0, 0), 0.2)
        let first = firstGrip(r.close(to: 0.7, then: 0.05))
        check(first == 10, "a close to 0.7 grips two observations (15 ms) after it passed 0.55, still closing (\(String(describing: first)))")
        check(r.stream.gripAssisted && r.stream.catchWindow?.assistedAt != nil, "the press is the window's")
        check(firstGrip(stock.close(to: 0.7, then: 0.05)) == nil, "the stock grip never presses at 0.7")
        // From the press the latch holds as any press does: past the window's end, through a hidden finger's grace.
        check(r.hold(grip(0, 0.7), 1.5).allSatisfy { $0.grip == 1 }, "the assisted grip holds past the window's end")
        check(r.hold(grip(0, 0.7, hidden: 2), 0.05).allSatisfy { $0.grip == 1 }, "and through 50 ms of a hidden finger")
        check(r.hold(grip(0, 0.5), 0.2).allSatisfy { $0.grip == 1 }, "and opening part-way (0.5, above the 0.35 release)")
        check(r.step(grip(0, 0.3)).grip == 0, "it releases at the stock threshold")
        check(r.reports.count == 1 && r.reports.first?.end == .assisted && r.reports.first?.stockSettled == true
              && r.reports.first?.stockAt == nil && r.reports.first?.heldCapped == true
              && r.reports.first?.assistedHeld.map { abs($0 - KleptonCatchWindow.holdReportCap) < 0.02 } == true,
              "one report: assisted, held past the report's cap, and the stock press would never have come")
        // One assisted press per window: closing again does not grip early.
        _ = r.hold(grip(0, 0), 0.1)
        check(firstGrip(r.close(to: 0.7, then: 0.2)) == nil, "a second close does not grip (one press per window)")

        // A close that settles part-way does not press: a hand hovering at 0.55-0.7 while the object is in flight.
        var settle = Rig(alyx)
        settle.fistPull(); _ = settle.hold(grip(0, 0), 0.2)
        check(firstGrip(settle.close(to: 0.6, rate: 8, then: 0.3)) == nil && settle.hold(grip(0, 0.65), 0.3).allSatisfy { $0.grip == 0 },
              "a close that stops at 0.6, then drifts to 0.65, never presses")
        // A finger rebound right after the release (0.58 for three observations) does not press either.
        var rebound = Rig(alyx)
        rebound.fistPull()
        let bounce = rebound.hold(grip(0, 0.58), 0.033) + rebound.hold(grip(0, 0), 0.4)
        check(bounce.allSatisfy { $0.grip == 0 } && rebound.stream.catchWindow?.assistedAt == nil,
              "a 0.58 rebound for three observations is no press")
        // A ready claw: the hand half-closes to 0.6 at +0.15 s and waits; the object arrives at +0.5 s and the hand
        // closes. The press comes with that close, ahead of the stock press, not mid-flight.
        var claw = Rig(alyx), clawStock = Rig(noCatch)
        claw.fistPull(); clawStock.fistPull()
        let opened = claw.t
        var clawOuts = claw.hold(grip(0, 0.1), 0.15) + claw.hold(grip(0, 0.6), 0.35)
        var stockOuts = clawStock.hold(grip(0, 0.1), 0.15) + clawStock.hold(grip(0, 0.6), 0.35)
        check(clawOuts.allSatisfy { $0.grip == 0 }, "the claw at 0.6 does not press while the object flies")
        clawOuts += claw.close(from: 0.6, to: 0.95, then: 0.2); stockOuts += clawStock.close(from: 0.6, to: 0.95, then: 0.2)
        if let a = firstGrip(clawOuts), let b = firstGrip(stockOuts), let at = claw.stream.catchWindow?.assistedAt {
            check(a < b && at - opened > 0.5, "the closing hand presses at arrival (+\(at - opened) s), \(b - a) observations before the stock grip")
        } else { check(false, "the claw's close at arrival presses") }

        // A full, fast close: the window presses 44 ms before the stock grip would, and the report knows when that was.
        var fast = Rig(alyx), plain = Rig(noCatch)
        fast.fistPull(); plain.fistPull()
        _ = fast.hold(grip(0, 0), 0.2); _ = plain.hold(grip(0, 0), 0.2)
        let a = fast.hold(grip(0, 0.95), 0.2), b = plain.hold(grip(0, 0.95), 0.2)
        let pa = firstGrip(a), pb = firstGrip(b)
        check(pa == 2 && pb == 6, "a full close: the window presses on frame 2, the stock grip on frame 6 (\(String(describing: pa)), \(String(describing: pb)))")
        check(zip(a, b).allSatisfy { x, y in x.grip >= y.grip }, "never later than the stock grip")
        check(fast.reports.isEmpty && fast.stream.catchWindow?.stockAt != nil, "the window lasts while its hold does")
        _ = fast.hold(grip(0, 0), 0.05); _ = plain.hold(grip(0, 0), 0.05)
        if let w = fast.reports.first, let at = w.stockAt, let pressed = w.assistedAt {
            check(w.end == .assisted && abs((at - pressed) - 4 * dt) < 1e-6, "the report: stock 4 frames after the assisted press")
            check(abs(at - (pressed + 4 * dt)) < 1e-6 && w.assistedHeld.map { abs($0 - 16 * dt) < 1e-6 } == true
                  && w.heldCapped == false, "and the hold's length (\(String(describing: w.assistedHeld)) s)")
        } else { check(false, "a full close in the window is reported with its stock press") }

        // The same close outside any window does not grip early: before a pull, after a slow one, after the window ends.
        var before = Rig(alyx)
        _ = before.hold(grip(0, 0), 0.3)
        check(firstGrip(before.close(to: 0.7, then: 0.5)) == nil, "no pull, no early grip")
        var slow = Rig(alyx)
        slow.fistPull(peak: 1.0); _ = slow.hold(grip(0, 0), 0.2)
        check(firstGrip(slow.close(to: 0.7, then: 0.5)) == nil, "a slow fist: no window, no early grip")
        var late = Rig(alyx)
        late.fistPull(); _ = late.hold(grip(0, 0), 0.85)
        check(firstGrip(late.close(to: 0.7, then: 0.5)) == nil, "after the window (0.8 s) the close does not grip")
        check(late.reports.first?.end == .expired && late.reports.first.map { abs($0.endedAt! - $0.opened - 0.8) < 1e-9 } == true,
              "the window expired 0.8 s after it opened")
        // The hand must open again after the window opens: a hand that stays part-closed is not a new close.
        var relaxed = Rig(alyx)
        relaxed.fistPull()
        check(firstGrip(relaxed.close(from: 0.45, to: 0.7, then: 0.5)) == nil, "a hand that closes again without opening first does not grip early")
        // With one finger hidden, the other two at twoFingerCurl (0.65), still closing, press; under it they do not.
        var two = Rig(alyx)
        two.fistPull(); _ = two.hold(grip(0, 0), 0.2)
        let twoOuts = two.close(to: 0.8, then: 0.05, hidden: 3)
        check(firstGrip(twoOuts) == 11, "two visible fingers closing to 0.8 grip in the window (\(String(describing: firstGrip(twoOuts))))")
        check(two.reports.isEmpty && two.stream.catchWindow?.assistedCurl.map { abs($0 - 0.8) < 1e-4 } == true,
              "the press records the two fingers' mean")
        var twoLow = Rig(alyx)
        twoLow.fistPull(); _ = twoLow.hold(grip(0, 0), 0.2)
        check(firstGrip(twoLow.close(to: 0.6, then: 0.3, hidden: 3)) == nil, "two visible fingers at 0.6 do not")
        // A pinch lock's window works the same way.
        var p = Rig(alyx)
        p.pinchPull(); _ = p.hold(grip(0, 0), 0.2)
        check(firstGrip(p.close(to: 0.7, then: 0.05)) == 10, "after a pinch lock the close grips too")
        // The stock press first: the window changes nothing and says so.
        var stockFirst = Rig(alyx), reference = Rig(noCatch)
        stockFirst.fistPull(); reference.fistPull()
        let s1 = stockFirst.hold(grip(0, 0.4), 0.1) + stockFirst.hold(grip(0, 0.95), 0.2)
        let s2 = reference.hold(grip(0, 0.4), 0.1) + reference.hold(grip(0, 0.95), 0.2)
        check(s1.map(\.grip) == s2.map(\.grip), "a window that never armed leaves the stock grip exactly as it was")
        check(stockFirst.reports.first?.end == .stock, "reported as a stock press")
    }

    // MARK: The gun hand and a held object

    static func unaffected() {
        // The weapon hand: the same pull and close publish exactly what they would without the catch assist.
        var gun = Rig(alyx, side: 1, weaponHand: 1), plain = Rig(noCatch, side: 1, weaponHand: 1)
        check(!gun.serves, "offhand: the assist does not serve the weapon hand")
        var outs: [[Float]] = [[], []]
        for (i, rig) in [gun, plain].enumerated() {
            var r = rig
            r.fistPull(); _ = r.hold(grip(1, 0), 0.2)
            outs[i] = (r.close(to: 0.7, then: 0.5) + r.hold(grip(1, 0.95), 0.3) + r.hold(grip(1, 0), 0.2)).map(\.grip)
            if i == 0 { gun = r } else { plain = r }
        }
        check(outs[0] == outs[1] && !outs[0].isEmpty, "the weapon hand's grip is the stock grip, frame for frame")
        check(gun.openings.isEmpty && gun.reports.isEmpty && gun.stream.catchWindow == nil, "and it never has a window")
        let c = Profile.build100Catch
        check(c.serves(hand: 0, weaponHand: 1, gunCurl: true) && !c.serves(hand: 1, weaponHand: 1, gunCurl: true)
              && c.serves(hand: 1, weaponHand: 0, gunCurl: true) && !c.serves(hand: 0, weaponHand: 0, gunCurl: false),
              "offhand follows the weapon hand (a left-handed player's off hand is the right)")
        var both = c; both.hands = .both
        check(both.serves(hand: 1, weaponHand: 1, gunCurl: false) && !both.serves(hand: 1, weaponHand: 1, gunCurl: true)
              && both.serves(hand: 0, weaponHand: 1, gunCurl: true), "both: the weapon hand only where gun curl does not run")
        // A left-handed player: the right hand is the off hand and gets the window.
        var lefty = Rig(alyx, side: 1, weaponHand: 0)
        lefty.fistPull(); _ = lefty.hold(grip(1, 0), 0.2)
        check(lefty.serves && firstGrip(lefty.close(to: 0.7, then: 0.05)) == 10, "with the left hand the weapon hand, the right catches")
        // A held object: the window never releases, re-presses or shortens a grip.
        var carry = Rig(alyx), carryPlain = Rig(noCatch)
        carry.fistPull(); carryPlain.fistPull()
        let x = carry.hold(grip(0, 0), 0.2) + carry.hold(grip(0, 0.95), 2.0) + carry.hold(grip(0, 0.95, hidden: 1), 0.05)
            + carry.hold(grip(0, 0.5), 0.3) + carry.hold(grip(0, 0.2), 0.1)
        let y = carryPlain.hold(grip(0, 0), 0.2) + carryPlain.hold(grip(0, 0.95), 2.0)
            + carryPlain.hold(grip(0, 0.95, hidden: 1), 0.05) + carryPlain.hold(grip(0, 0.5), 0.3)
            + carryPlain.hold(grip(0, 0.2), 0.1)
        let firstX = firstGrip(x)!, firstY = firstGrip(y)!
        check(firstX < firstY && Array(x[firstY...]).map(\.grip) == Array(y[firstY...]).map(\.grip),
              "an object caught by the window is held and let go exactly as the stock grip holds it")
        check(carry.openings.count == 1 && carry.assistedReleases.count == 1,
              "and letting go of the window's grip opens no second window")
        // An object carried fast and held a second is the stock grip throughout, and letting it go opens no window.
        var holding = Rig(alyx), holdingPlain = Rig(noCatch)
        _ = holding.hold(grip(0, 0), 0.3); _ = holdingPlain.hold(grip(0, 0), 0.3)
        let h1 = holding.hold(grip(0, 0.95), 0.5, speed: 3) + holding.hold(grip(0, 0.6), 0.5) + holding.hold(grip(0, 0), 0.1)
            + holding.close(to: 0.7, then: 0.3)
        let h2 = holdingPlain.hold(grip(0, 0.95), 0.5, speed: 3) + holdingPlain.hold(grip(0, 0.6), 0.5)
            + holdingPlain.hold(grip(0, 0), 0.1) + holdingPlain.close(to: 0.7, then: 0.3)
        check(h1.map(\.grip) == h2.map(\.grip) && holding.openings.isEmpty,
              "a held grip is the stock grip until it opens, and a long hold let go opens no window")
    }

    // MARK: Ending

    static func ending() {
        // Tracking lost ends the window; after it the close does not grip early.
        var lost = Rig(alyx)
        lost.fistPull(); _ = lost.hold(grip(0, 0), 0.1)
        lost.step(grip(0, 0), tracked: false)
        check(lost.reports.first?.end == .lost && lost.stream.catchWindow == nil, "tracking lost ends the window (lost)")
        _ = lost.hold(grip(0, 0), 0.2)
        check(firstGrip(lost.close(to: 0.7, then: 0.4)) == nil, "and nothing presses early after it")
        // A reset of the controls (teleport, room, blocked input) and a reserved selection end it too.
        var reset = Rig(alyx)
        reset.fistPull(); reset.stream.resetControls(at: reset.t); reset.reports += reset.stream.takeCatchReports()
        check(reset.reports.first?.end == .reset, "resetControls ends the window (reset)")
        var selection = Rig(alyx)
        selection.fistPull(); selection.stream.resetSelection(at: selection.t)
        selection.reports += selection.stream.takeCatchReports()
        check(selection.reports.first?.end == .selection, "resetSelection ends the window (selection)")
        // A stall longer than 0.15 s between observations.
        var stall = Rig(alyx)
        stall.fistPull(); stall.t += 0.3; stall.step(grip(0, 0))
        check(stall.reports.first?.end == .lost, "a stall ends the window")
        // A new pull replaces a window that has not pressed (a pinch pull, which leaves the grip alone, 0.62 s later).
        var again = Rig(alyx)
        again.fistPull(); _ = again.hold(grip(0, 0), 0.05)
        again.pinchPull(lock: 0.25)
        check(again.reports.count == 1 && again.reports.first?.end == .replaced && again.stream.catchWindow?.source == .pinch
              && again.openings.count == 2, "a new pull replaces the window (replaced)")
        // A fist lock made inside an open window is itself a looser close: it presses early, and is reported so; letting
        // it go is the release of the window's grip, which opens nothing.
        var lockAgain = Rig(alyx)
        lockAgain.fistPull(); _ = lockAgain.hold(grip(0, 0), 0.1)
        let relock = lockAgain.hold(grip(0, 0.95), 0.2, speed: 3)
        _ = lockAgain.hold(grip(0, 0), 0.1)
        check(firstGrip(relock) == 2 && lockAgain.reports.first?.end == .assisted
              && lockAgain.reports.first?.stockAt != nil, "a fist inside a window presses on the window's terms")
        check(lockAgain.openings.count == 1 && lockAgain.stream.catchWindow == nil,
              "and its release, fast as it was, opens no second window")
        // The weapon hand changing (KleptonControllers cancels with .role).
        var role = Rig(alyx)
        role.fistPull(); role.stream.cancelCatchWindow(.role); role.reports += role.stream.takeCatchReports()
        check(role.reports.first?.end == .role, "a role change ends it (role)")
        // An assisted press then lost: the report keeps the press and says the stock comparison is unknown.
        var unknown = Rig(alyx)
        unknown.fistPull(); _ = unknown.hold(grip(0, 0), 0.2); _ = unknown.close(to: 0.7, then: 0.05)
        unknown.step(grip(0, 0.7), tracked: false)
        check(unknown.reports.first?.end == .assisted && unknown.reports.first?.stockSettled == false
              && unknown.reports.first?.assistedHeld != nil, "assisted, stock unknown")
        // The mapper on its own, as hand_parity drives it: a reset keeps the waiting reports.
        var m = KleptonHandGestures(triggerMode: .pinch, profile: alyx), t = 1.0
        for _ in 0..<20 { t += dt; _ = m.update(grip(0, 0), hand: 0, at: t) }
        m.openCatchWindow(.init(source: .pinch, lockHeld: 0.3, peak: 1.2), at: t)
        m.endCatchWindow(.replaced, at: t)
        m.openCatchWindow(.init(source: .pinch, lockHeld: 0.3, peak: 1.2), at: t)
        m.reset()
        let kept = m.takeCatchReports()
        check(kept.map { $0.end } == [.replaced, .reset] && m.takeCatchReports().isEmpty, "reports survive a reset and are taken once")
    }

    // MARK: The Build 100 review's cases

    static func review() {
        // A pinch held to aim (2.9 s), fast only in its first 0.2 s, let go while still: no window (a near miss, long),
        // and a half-close after it does not press.
        var aim = Rig(alyx)
        _ = aim.hold(grip(0, 0), 0.3)
        for i in 0..<264 { aim.step(hand(0, [0, 0, 0], pinch: true), speed: i < 18 ? 1.1 : 0.1) }
        aim.step(grip(0, 0)); _ = aim.hold(grip(0, 0), 0.05)
        check(aim.openings.isEmpty && aim.misses.map(\.why) == [.long], "a 2.9 s aiming pinch let go opens no window")
        check(firstGrip(aim.close(to: 0.7, rate: 20, then: 0.2)) == nil, "and the close after it is the stock grip's")
        // A pinch of 0.6 s whose fast part (2 m/s) came in its first 0.15 s: the peak is the lock's last 0.4 s, so none.
        var early = Rig(alyx)
        _ = early.hold(grip(0, 0), 0.3)
        for i in 0..<54 { early.step(hand(0, [0, 0, 0], pinch: true), speed: i < 14 ? 2 : 0.3) }
        early.step(grip(0, 0))
        check(early.openings.isEmpty && early.misses.first?.why == .slow && early.misses.first?.opening.peak == 0.3,
              "a pinch whose peak came early opens no window")
        // A pinch held a second and more: no window, whatever its speed.
        var longPinch = Rig(alyx); longPinch.pinchPull(lock: 1.2, peak: 3)
        check(longPinch.openings.isEmpty && longPinch.misses.map(\.why) == [.long], "a pinch held 1.2 s opens no window")

        // S6: a fist flick at 3.9 m/s 0.15-0.2 s before the release and 0.64 at it; the hand closes fast, the window
        // presses, and the fingers dip to 0.30 at once. The grip is held through the dip (minAssistedHold), its release
        // opens no second window, and the flick's speed is not handed on.
        var s6 = Rig(alyx)
        _ = s6.hold(grip(0, 0), 0.3)
        for i in 0..<27 {
            let ago = Double(27 - i) * dt
            s6.step(grip(0, 0.95), speed: ago > 0.2 ? 0.2 : ago > 0.14 ? 3.9 : 0.64)
        }
        s6.step(grip(0, 0), speed: 0.64)
        let opened = s6.t, pullBoosts = s6.boosts.count
        let caught = s6.close(to: 0.8, rate: 9, then: 0, speed: 0.3)
        let dip = s6.hold(grip(0, 0.3), 0.033, speed: 0.3) + s6.hold(grip(0, 0), 0.3, speed: 0.3)
        if let at = s6.reports.first?.assistedAt, let heldFor = s6.reports.first?.assistedHeld {
            check(firstGrip(caught) != nil && at - opened < 0.1, "S6: the fast close presses (+\(at - opened) s)")
            check(abs(heldFor - KleptonCatchWindow.minAssistedHold) < dt + 1e-9 && dip.prefix(4).allSatisfy { $0.grip == 1 },
                  "S6: the dip to 0.30 does not drop it; held \(heldFor) s")
        } else { check(false, "S6: an assisted press, reported with its hold") }
        check(s6.openings.count == 1 && s6.boosts.count == pullBoosts && s6.assistedReleases.count == 1,
              "S6: one window only, and no boosted release")
        // An assisted grip dropped within minAssistedHold (two fingers hidden: the latch's grace runs out) while the hand
        // moves fast is not a throw: no boost. The same short stock grip is boosted, as the throw assist always did.
        func dropped(_ profile: Profile) -> Rig {
            var r = Rig(profile)
            r.fistPull(); _ = r.hold(grip(0, 0), 0.2)
            r.boosts.removeAll()  // the pull's own release
            _ = r.hold(grip(0, 0.95), 0.08, speed: 3)
            _ = r.hold(hand(0, [0.95, 0.95, 0.95], hidden: 2, alsoHidden: 3), 0.05, speed: 3)
            _ = r.hold(hand(0, [0.95, 0.95, 0.95], hidden: 2, alsoHidden: 3), 0.07, speed: 0.4)
            _ = r.hold(grip(0, 0.2), 0.1, speed: 0.4)
            return r
        }
        let short = dropped(alyx), shortStock = dropped(noCatch)
        check(short.assistedReleases.first.map { $0 < KleptonCatchWindow.minAssistedHold } == true && short.boosts.isEmpty,
              "a window's grip dropped after \(short.assistedReleases.first ?? -1) s hands the game no throw")
        check(!shortStock.boosts.isEmpty, "(the stock grip's same short release is boosted)")

        // S2: a punch (a fist 0.4 s, 3 m/s away from the head in its last 0.1 s) then a loose fist: no window, no grip.
        var punch = Rig(alyx); punch.head = SIMD3(0, 1.6, 0)
        punch.fistPull(fist: 0.4, peak: 3, direction: SIMD3(0, 0, -1)); _ = punch.hold(grip(0, 0), 0.2)
        check(punch.openings.isEmpty && punch.misses.first?.why == .direction
              && punch.misses.first?.opening.towardHead.map { $0 < -0.4 } == true, "a punch opens no window (direction)")
        check(firstGrip(punch.close(to: 0.7, then: 0.3)) == nil, "and the loose fist after it is the stock grip's")
        // A pull back toward the head, or up, opens one.
        var back = Rig(alyx); back.head = SIMD3(0, 1.6, 0)
        back.fistPull(direction: simd_normalize(SIMD3(-0.2, 0.5, 0.3)))
        check(back.openings.first.map { $0.towardHead.map { $0 > 0.99 } == true } == true, "a flick toward the head opens a window")
        var up = Rig(alyx); up.head = SIMD3(0, 1.6, 0)
        up.fistPull(direction: SIMD3(0, 0.8, -0.6))
        check(up.openings.count == 1 && up.openings.first?.up == 0.8, "a flick up and forward opens one")

        // S7: a stall (no observation for 0.17 s) with the fist still closed resets the controls; that dropped grip is
        // not a lock let go.
        var s7 = Rig(alyx)
        _ = s7.hold(grip(0, 0), 0.3)
        for i in 0..<27 { s7.step(grip(0, 0.95), speed: i >= 18 ? 2.5 : 0.2) }
        s7.t += 0.17; s7.step(grip(0, 0.95))
        _ = s7.hold(grip(0, 0.95), 0.1); _ = s7.hold(grip(0, 0), 0.2)
        check(s7.openings.isEmpty, "a stall with the fist closed opens no window")
        check(firstGrip(s7.close(to: 0.7, then: 0.3)) == nil, "and nothing presses early after it")

        // Two fingers press with the third hidden; it stays hidden 0.4 s, then the whole fist shows: held throughout.
        var hiddenHold = Rig(alyx)
        hiddenHold.fistPull(); _ = hiddenHold.hold(grip(0, 0), 0.2)
        let twoOuts = hiddenHold.hold(hand(0, [0.8, 0.8, 0.8], hidden: 3), 0.4) + hiddenHold.hold(grip(0, 0.9), 0.4)
        if let first = firstGrip(twoOuts) {
            check(twoOuts[first...].allSatisfy { $0.grip == 1 }, "a two-finger press holds while the finger stays hidden")
        } else { check(false, "a two-finger press with the finger hidden presses") }

        // An early flick and a late release, through the pose path: the flick peaks at 2.5 m/s about 0.3 s before the
        // hand opens and decays to 1.1 m/s by 0.24 s before it. The peak is taken over the lock, so it opens a window.
        var late = Rig(alyx)
        late.posePath = (KleptonHandPoseFilter(), KleptonHandMotion())
        _ = late.hold(grip(0, 0), 0.3)
        let frames = 45
        for i in 0..<frames {
            let ago = Double(frames - i) * dt
            let speed: Float = ago > 0.4 ? 0.2 : ago > 0.3 ? 2.5 : ago > 0.24 ? Float(2.5 - (0.3 - ago) / 0.06 * 1.4) : 1.1
            late.step(grip(0, 0.95), velocity: SIMD3(0, speed, 0))
        }
        late.step(grip(0, 0), velocity: SIMD3(0, 1.0, 0))
        let lastFifth = late.measured.filter { late.t - $0.t <= 0.2 }.map(\.v).max() ?? 0
        check(lastFifth < 1.4, "the measured speed in the last 0.2 s stays under minPeak (\(lastFifth) m/s)")
        check(late.openings.count == 1 && (late.openings.first?.peak ?? 0) >= 2,
              "the lock's peak opens a window (\(late.openings.first?.peak ?? 0) m/s)")
    }

    // MARK: Log line, switch, profile

    static func logAndSwitch() {
        var w = KleptonCatchWindow(source: .fist, lockHeld: 0.22, peak: 3.41, opened: 100, until: 100.8)
        w.assistedAt = 100.47; w.assistedCurl = 0.58; w.stockAt = 100.56; w.stockSettled = true; w.end = .assisted
        check(w.logLine(hand: 0, now: 101.25) == "L fist lock 0.22 s, peak 3.41 m/s: assisted grip +0.47 s (curl 0.58), "
              + "stock +0.56 s; opened 1.25 s ago", "the assisted line (\(w.logLine(hand: 0, now: 101.25)))")
        w.stockAt = nil
        check(w.logLine(hand: 1, now: 101).hasSuffix("(curl 0.58), stock never; opened 1.00 s ago")
              && w.logLine(hand: 1, now: 101).hasPrefix("R fist"), "stock never")
        w.stockSettled = false
        check(w.logLine(hand: 0, now: 101).contains("stock unknown;"), "stock unknown")
        var d = KleptonCatchWindow(source: .fist, lockHeld: 0.22, peak: 3.41, towardHead: 0.62, up: -0.05, opened: 100,
                                   until: 100.8)
        d.assistedAt = 100.47; d.assistedCurl = 0.58; d.assistedHeld = 0.033; d.stockSettled = true; d.end = .assisted
        check(d.logLine(hand: 0, now: 101.25) == "L fist lock 0.22 s, peak 3.41 m/s (head +0.62, up -0.05): assisted grip "
              + "+0.47 s (curl 0.58) held 0.03 s, stock never; opened 1.25 s ago",
              "the line with the peak's direction and the hold (\(d.logLine(hand: 0, now: 101.25)))")
        d.assistedHeld = 1; d.heldCapped = true; d.towardHead = nil
        check(d.logLine(hand: 0, now: 102).contains("(head ?, up -0.05): assisted grip +0.47 s (curl 0.58) held 1.00+ s, "),
              "a hold past the cap, and no head pose")
        let miss = KleptonCatchAssist.Miss(opening: .init(source: .pinch, lockHeld: 2.93, peak: 1.1, towardHead: -0.2, up: 0.9),
                                           why: .long)
        check(miss.logLine(hand: 0) == "L pinch lock 2.93 s, peak 1.10 m/s (head -0.20, up +0.90): no window (long)",
              "the near-miss line (\(miss.logLine(hand: 0)))")
        var s = KleptonCatchWindow(source: .pinch, lockHeld: 0.41, peak: 1.52, opened: 50, until: 50.8)
        s.stockAt = 50.62; s.stockCurl = 0.8; s.end = .stock
        check(s.logLine(hand: 0, now: 50.62) == "L pinch lock 0.41 s, peak 1.52 m/s: stock grip +0.62 s (curl 0.80); "
              + "opened 0.62 s ago", "the stock line")
        var e = KleptonCatchWindow(source: .fist, lockHeld: 0.3, peak: 2.1, opened: 10, until: 10.8)
        e.end = .expired; e.endedAt = 10.8
        check(e.logLine(hand: 0, now: 10.81) == "L fist lock 0.30 s, peak 2.10 m/s: no grip, expired +0.80 s; opened 0.81 s ago",
              "the expired line")
        e.end = .lost; e.endedAt = 10.31
        check(e.logLine(hand: 0, now: 10.32) == "L fist lock 0.30 s, peak 2.10 m/s: no grip, cancelled (lost) +0.31 s; "
              + "opened 0.32 s ago", "the cancelled line")
        e.end = .replaced; e.endedAt = nil
        check(e.logLine(hand: 0, now: 10.2) == "L fist lock 0.30 s, peak 2.10 m/s: no grip, replaced; opened 0.20 s ago",
              "a line without an end time")

        // The A/B switch (airlock.catchAssist): false in any spelling turns it off; absent or true keeps it.
        for off: Any in [false, NSNumber(value: false), NSNumber(value: 0), "NO", "no", "false", "0", "off"] {
            check(Profile.catchSwitchedOff(off), "\(off) switches the catch assist off")
        }
        for on: Any? in [nil, true, NSNumber(value: true), "YES", "true", "1", "on", 2] {
            check(!Profile.catchSwitchedOff(on), "\(String(describing: on)) leaves it on")
        }
        check(Profile.catchAssistKey == "airlock.catchAssist", "the defaults key")
        let switched = alyx.applyingCatchSwitch(false)
        check(switched.assists.catch == nil && switched.sha != alyx.sha && alyx.applyingCatchSwitch(nil) == alyx
              && alyx.applyingCatchSwitch("YES") == alyx, "the switch takes assists.catch out, and only when false")
        var expected = alyx; expected.assists.catch = nil
        check(switched == expected, "and nothing else")
        check(Profile.generic.applyingCatchSwitch(false) == .generic, "a profile without the assist is unchanged")
        let line = switched.logLine(source: "packaged", built: [], catchAssist: switched.assists.catch != nil)
        check(line.hasSuffix(" catch=off") && alyx.logLine(source: "packaged", built: [], catchAssist: true).hasSuffix(" catch=on"),
              "the profile line says whether the catch assist ran")
        var r = Rig(switched)
        r.fistPull(); _ = r.hold(grip(0, 0), 0.2)
        check(r.assist == nil && firstGrip(r.close(to: 0.7, then: 0.5)) == nil, "switched off, the close does not grip")

        // The profile: packaged alyx carries it, the defaults do not, and an override can change or remove it.
        check(Profile.packaged["alyx"]?.assists.catch == Profile.build100Catch && alyx.assists.catch == Profile.build100Catch,
              "packaged alyx has the catch assist")
        for id in ["_default", "_default-shooter", "fallout4vr"] {
            check(Profile.packaged[id] != nil && Profile.packaged[id]?.assists.catch == nil, "\(id) has none")
        }
        let c = Profile.build100Catch
        check(c.windowS == 0.8 && c.closeCurl == 0.55 && c.twoFingerCurl == 0.65 && c.dwellMs == 15 && c.minPeak == 1.4
              && c.maxFistS == 0.7 && c.minPinchPeak == 1.4 && c.maxPinchS == 1.0 && c.hands == .offhand,
              "the research's numbers, with the review's pinch limits")
        do {
            let known = ["alyx": alyx]
            let wide = try Profile.decode(Data(#"{"assists":{"catch":{"windowS":1.0}}}"#.utf8), known: known, fallback: alyx)
            check(wide.assists.catch?.windowS == 1.0 && wide.assists.catch?.closeCurl == 0.55, "an override changes one number")
            let none = try Profile.decode(Data(#"{"assists":{"catch":null}}"#.utf8), known: known, fallback: alyx)
            check(none.assists.catch == nil, "null turns it off")
        } catch { check(false, "catch overrides decode: \(error)") }
    }

    static func main() {
        opening()
        pressing()
        unaffected()
        ending()
        review()
        logAndSwitch()
        print("\(checks) catch-assist checks; \(failures) failures. Scripted hands at 90 Hz; whether the game catches is a session's to show.")
        if failures > 0 { exit(1) }
    }
}
