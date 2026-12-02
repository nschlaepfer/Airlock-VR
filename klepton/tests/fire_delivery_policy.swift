import Foundation
import simd

// Link fire_delivery_transport.c and fire_delivery_consumer.cpp. This exercises
// the real Swift policy -> raw buttons -> C serial/history -> C++ pulse route.
// The fixture supplies native eligibility; it is not an ARKit or game test.
@_silgen_name("test_fire_transport_reset") private func resetTransport()
@_silgen_name("test_fire_consumer_reset") private func resetConsumer()
@_silgen_name("test_fire_publish") private func publishRaw(_ time: Double, _ hand: Int32, _ buttons: UInt32, _ invalidate: Int32)
@_silgen_name("test_fire_sequence") private func sequence(_ time: Double, _ hand: Int32) -> UInt64
@_silgen_name("test_fire_tick") private func consume(_ time: Double, _ hand: Int32, _ eligible: Int32) -> Int32

@main enum FireDeliveryPolicyTests {
    static var checks = 0
    static var failures = 0
    static func check(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition { failures += 1; if failures < 30 { print("FAIL: \(message)") } }
    }
    static let ready = KleptonPewPew.Output(posture: true, reason: .ready, gate: .ready)
    static let pressed = KleptonPewPew.Output(pressed: true, closing: true, posture: true, reason: .pressed, gate: .pressed)
    static let ordinary: [KleptonPewPew.Gate] = [.thumbBent, .thumbPalm, .thumbContact, .support, .thumbApproach]
    static func decision(_ fire: KleptonPewPew.Output, _ controls: KleptonGestureOutput = .init(),
                         enabled: Bool = true, poseReady: Bool = true, blocked: Bool = false,
                         reserved: Bool = false, interrupted: Bool = false) -> KleptonFireDeliveryPolicy.Decision {
        KleptonFireDeliveryPolicy.evaluate(fire: fire, controls: controls, enabled: enabled,
            poseReady: poseReady, blocked: blocked, reserved: reserved, interrupted: interrupted)
    }
    static func publish(_ time: Double, _ hand: Int, _ fire: KleptonPewPew.Output,
                        controls: KleptonGestureOutput = .init(), override: KleptonFireDeliveryPolicy.Decision? = nil) {
        let d = override ?? decision(fire, controls)
        var input = controls
        input.opticalFireMode = true
        input.opticalFire = d.opticalFire
        publishRaw(time, Int32(hand), input.rawButtons(hand: hand), d.invalidateHistory ? 1 : 0)
    }
    static func tick(_ time: Double, _ hand: Int, eligible: Bool = true) -> Bool {
        consume(time, Int32(hand), eligible ? 1 : 0) != 0
    }
    static func reset(_ hand: Int) {
        resetTransport(); resetConsumer(); publish(0, hand, ready)
        check(!tick(0, hand), "neutral starts released")
    }
    static func canceledPulse(_ d: KleptonFireDeliveryPolicy.Decision, hand: Int) {
        reset(hand); publish(0.001, hand, pressed)
        publish(0.012, hand, pressed, override: d)
        check(!tick(0.022, hand), "hard cancellation drops pending 11ms edge")
        check(sequence(0.022, Int32(hand)) == 1, "hard cancellation does not republish a replacement edge")
        publish(0.023, hand, ready)
        check(!tick(0.044, hand), "neutral recovery cannot replay canceled edge")
    }
    static func policyMatrix() {
        for gate in KleptonPewPew.Gate.allCases {
            let output = KleptonPewPew.Output(gate: gate)
            let d = decision(output)
            check(!d.opticalFire, "rejected \(gate) never grants fire")
            check(d.invalidateHistory == !ordinary.contains(gate), "\(gate) classified explicitly")
        }
        for hand in 0...1 {
            for gate in ordinary {
                let rejected = KleptonPewPew.Output(gate: gate)
                for poll in [0.015, 0.022222, 0.033333, 0.05, 0.08] {
                    reset(hand); publish(0.001, hand, pressed); publish(0.012, hand, rejected)
                    check(tick(poll, hand), "11ms pull survives ordinary \(gate) until delayed poll")
                    check(!tick(poll + 0.02, hand), "retained \(gate) edge releases next input tick")
                    check(!tick(poll + 0.04, hand), "retained \(gate) edge never repeats")
                }
                reset(hand); publish(0.001, hand, pressed); check(tick(0.006, hand), "held press delivered")
                publish(0.012, hand, rejected)
                check(!tick(0.022, hand), "ordinary rejection immediately releases already consumed held level")
                check(!tick(0.044, hand), "no extra shot from released held level")
                reset(hand); publish(0.012, hand, rejected)
                check(!tick(0.022, hand), "posture rejection without an admitted pull cannot shoot")
                reset(hand); publish(0.001, hand, pressed); publish(0.012, hand, rejected)
                publish(0.09, hand, rejected)
                check(!tick(0.12, hand), "reused ordinary rejection cannot renew stale history")
            }
            let hardGates = KleptonPewPew.Gate.allCases.filter { !ordinary.contains($0) }
            for gate in hardGates { canceledPulse(decision(.init(gate: gate)), hand: hand) }
            for fire in [pressed, KleptonPewPew.Output(gate: .thumbBent)] {
                for d in [decision(fire, enabled: false), decision(fire, poseReady: false),
                          decision(fire, blocked: true), decision(fire, reserved: true),
                          decision(fire, interrupted: true)] {
                    check(!d.opticalFire && d.invalidateHistory, "explicit interruption overrides any current output")
                    canceledPulse(d, hand: hand)
                }
                let competitors: [KleptonGestureOutput] = [
                    .init(trigger: 1), .init(primary: true), .init(secondary: true), .init(menu: true),
                    .init(stickClick: true), .init(stickTouched: true)
                ]
                for controls in competitors { canceledPulse(decision(fire, controls), hand: hand) }
            }
            // Contract for the caller's two validation stages: later pose
            // failure must cancel; clearing an already recognized competing
            // action or restoring a pose cannot revive the early rejected edge.
            let stages = [
                (decision(pressed), decision(pressed, poseReady: false)),
                (decision(pressed, poseReady: false), decision(pressed)),
                (decision(pressed, .init(primary: true)), decision(pressed)),
                (decision(pressed, .init(stickTouched: true)), decision(pressed))
            ]
            for (early, final) in stages {
                let published = KleptonFireDeliveryPolicy.Decision(
                    opticalFire: early.opticalFire && final.opticalFire,
                    invalidateHistory: early.invalidateHistory || final.invalidateHistory)
                canceledPulse(published, hand: hand)
            }
            // Holding a gun and approaching, but not recognizing, another
            // control must not suppress a previously qualified index pull.
            for controls in [KleptonGestureOutput(grip: 1), .init(triggerClosing: true), .init(trigger: 0.74)] {
                check(decision(pressed, controls) == .init(opticalFire: true, invalidateHistory: false),
                      "grip/subthreshold gesture does not claim competing action")
            }
            reset(hand); publish(0.001, hand, pressed)
            publish(0.004, hand, pressed); publish(0.009, hand, pressed)
            check(sequence(0.01, Int32(hand)) == 1, "reused held observation creates no repeated serial")
            check(tick(0.011, hand), "held level delivered normally")
            check(tick(0.03, hand), "held level retains automatic-fire semantics")
            publish(0.032, hand, ready); check(!tick(0.04, hand), "held level releases normally")
            reset(hand); publish(0.001, hand, pressed); publish(0.005, hand, ready)
            publish(0.01, hand, pressed); publish(0.015, hand, .init(gate: .support))
            check(sequence(0.02, Int32(hand)) == 2, "two actual edges reach transport")
            check(tick(0.022, hand), "only latest unseen edge delivered")
            check(!tick(0.044, hand) && !tick(0.066, hand), "no backlog of older pulses")
            reset(hand); publish(0.001, hand, pressed); publish(0.012, hand, .init(gate: .support))
            check(!tick(0.022, hand, eligible: false), "inactive native context consumes edge")
            check(!tick(0.044, hand), "context recovery cannot replay it")
        }
        check(decision(.init(pressed: true, gate: .thumbBent)).invalidateHistory,
              "inconsistent rejection cannot manufacture fire")
        check(decision(.init(pressed: true, posture: true, gate: .ready)).invalidateHistory,
              "inconsistent admitted state is rejected")
    }

    // Independent segmented synthetic hand; the test follows recognizer output
    // through the policy, rather than teaching the recognizer a new gesture.
    static func pose(_ hand: Int, bent: Bool, support: Bool = true) -> KleptonHandSample {
        let rotation = simd_quatf(angle: 0.7, axis: simd_normalize(SIMD3<Float>(1, 2, 3)))
        func p(_ v: SIMD3<Float>) -> SIMD3<Float> {
            rotation.act(SIMD3(v.x * (hand == 1 ? -1 : 1), v.y, v.z)) + SIMD3(1, 0.4, -1)
        }
        let knuckles: [SIMD3<Float>] = [SIMD3(-0.025, 0.07, 0), SIMD3(0, 0.08, 0),
                                         SIMD3(0.02, 0.075, 0), SIMD3(0.045, 0.06, 0)]
        var fingers = knuckles.map { k in
            KleptonFingerSample(base: p(k * 0.5), knuckle: p(k), tip: p(k * 0.75 + SIMD3(0, support ? 0.025 : 0.07, 0)))
        }
        func segment(_ angle: Float, _ length: Float) -> SIMD3<Float> {
            SIMD3(0, cos(angle * .pi / 180) * length, sin(angle * .pi / 180) * length)
        }
        let pip = knuckles[0] + segment(0, 0.038)
        let dip = pip + segment(bent ? 45 : 0, 0.025)
        fingers[0].tip = p(dip + segment(bent ? 65 : 0, 0.018))
        return .init(tracked: true, wrist: p(.zero), thumb: p(SIMD3(-0.10, 0.06, 0)),
                     thumbBase: p(SIMD3(-0.02, 0.01, 0)), thumbKnuckle: p(SIMD3(-0.05, 0.03, 0)),
                     indexMiddle: p(pip), indexDistal: p(dip), fingers: fingers)
    }
    static func recognizerSequence() {
        for hand in 0...1 {
            reset(hand)
            var detector = KleptonPewPew()
            func sample(_ time: Double, _ bent: Bool, _ support: Bool = true) -> KleptonPewPew.Output {
                detector.update(pose(hand, bent: bent, support: support), side: hand, scale: 1,
                                observedAt: time, now: time, context: 1)
            }
            for time in [1.0, 1.02, 1.04] {
                let fire = sample(time, false)
                check(!fire.pressed && fire.posture, "observed complete neutral still arms normally")
                publish(time, hand, fire)
            }
            let dwell = sample(1.05, true)
            check(!dwell.pressed && dwell.gate == .dwell, "recognizer dwell is unchanged")
            publish(1.05, hand, dwell)
            let pull = sample(1.061, true)
            check(pull.pressed && pull.posture && pull.gate == .pressed, "recognizer independently admits pull")
            publish(1.061, hand, pull)
            let release = sample(1.072, true, false)
            check(!release.pressed && !release.posture && release.gate == .support,
                  "ordinary rejection still resets recognizer and held level")
            publish(1.072, hand, release)
            check(tick(1.08, hand), "actual 11ms recognizer pulse survives ordinary rejection")
            check(!tick(1.10, hand), "actual recognizer pulse delivered only once")
            for time in [1.101, 1.112, 1.123, 1.134] {
                let closed = sample(time, true)
                check(!closed.pressed, "restoring closed posture cannot rearm recognizer")
                publish(time, hand, closed)
            }
            check(!tick(1.15, hand), "no refire after closed-posture recovery")
            detector.reset(at: 1.16)
            let resetOutput = detector.update(pose(hand, bent: true), side: hand, scale: 1,
                                              observedAt: 1.16, now: 1.16, context: 1)
            check(!resetOutput.posture && decision(resetOutput).invalidateHistory,
                  "neutral default after reset remains a hard cancellation")
        }
    }
    static func hardCancellationSequence() {
        for hand in 0...1 { for cause in 0..<5 {
            reset(hand)
            var detector = KleptonPewPew()
            func sample(_ time: Double, _ bent: Bool, observedAt: Double? = nil) -> KleptonPewPew.Output {
                detector.update(pose(hand, bent: bent), side: hand, scale: 1,
                                observedAt: observedAt ?? time, now: time, context: 1)
            }
            for time in [1.0, 1.02, 1.04] { publish(time, hand, sample(time, false)) }
            publish(1.05, hand, sample(1.05, true))
            let admitted = sample(1.061, true)
            check(admitted.pressed, "recognizer admitted pull before hard cancellation")
            publish(1.061, hand, admitted)
            let heldSnapshot = sample(1.072, true)
            let competitors: [KleptonGestureOutput] = [.init(primary: true), .init(secondary: true),
                                                      .init(menu: true), .init(trigger: 1)]
            let canceled = cause == 4 ? decision(heldSnapshot, poseReady: false)
                                     : decision(heldSnapshot, competitors[cause])
            check(canceled.invalidateHistory && !canceled.opticalFire,
                  "competing action or late numerical pose failure hard-cancels")
            // Caller integration contract: the retained local snapshot remains
            // available to diagnostics, but internal recognition is fenced at
            // the cancellation time. This is not a new detector threshold.
            detector.reset(at: 1.072)
            check(heldSnapshot.pressed, "reset preserves local diagnostic snapshot")
            publish(1.072, hand, heldSnapshot, override: canceled)
            check(!tick(1.08, hand), "pending admitted edge canceled before input poll")
            let reused = sample(1.081, true, observedAt: 1.072)
            let afterReset = decision(reused)
            check(!reused.pressed && afterReset.invalidateHistory,
                  "same canceled observation cannot restore held state")
            if afterReset.invalidateHistory && (reused.posture || reused.gate != .neutral) {
                detector.reset(at: 1.081)
            }
            publish(1.081, hand, reused, override: afterReset)
            for time in [1.09, 1.11, 1.13] {
                let closed = sample(time, true)
                check(!closed.pressed, "new closed observation still requires neutral after hard cancellation")
                publish(time, hand, closed)
                check(!tick(time + 0.001, hand), "competing action ending cannot create a replacement shot")
                check(sequence(time + 0.001, Int32(hand)) == 1,
                      "canceled held input cannot increment serial on recovery")
            }
            for time in [1.15, 1.17, 1.19] {
                let neutral = sample(time, false)
                check(!neutral.pressed, "fresh neutral rearms without firing")
                publish(time, hand, neutral)
            }
            let dwell = sample(1.20, true)
            check(!dwell.pressed, "fresh pull still requires ordinary recognizer dwell")
            publish(1.20, hand, dwell)
            let fresh = sample(1.211, true)
            check(fresh.pressed, "new deliberate pull works after neutral recovery")
            publish(1.211, hand, fresh)
            check(sequence(1.22, Int32(hand)) == 2 && tick(1.22, hand),
                  "only genuinely rearmed pull creates second serial and fires")
            publish(1.23, hand, sample(1.23, false))
            check(!tick(1.24, hand), "new press releases normally")
        } }
    }
    static func delayedNeutralRecovery() {
        for hand in 0...1 { for lag in [0.0, 0.02, 0.03] { for cause in 0..<3 {
            reset(hand)
            var detector = KleptonPewPew()
            func sample(_ observation: Double, _ bent: Bool, support: Bool = true) -> KleptonPewPew.Output {
                detector.update(pose(hand, bent: bent, support: support), side: hand, scale: 1,
                                observedAt: observation, now: observation + lag, context: 1)
            }
            for observation in [1.0, 1.02, 1.04] { publish(observation + lag, hand, sample(observation, false)) }
            publish(1.05 + lag, hand, sample(1.05, true))
            let pull = sample(1.061, true)
            check(pull.pressed, "lagged recognizer admits original pull")
            publish(1.061 + lag, hand, pull)
            let stopped = sample(1.072, true, support: cause != 2)
            let stop = cause == 0 ? decision(stopped, .init(primary: true))
                                 : decision(stopped, poseReady: false)
            check(stop.invalidateHistory, "lagged competition or final pose failure cancels")
            if cause == 2 {
                check(!stopped.posture && stopped.gate == .support,
                      "late pose failure after ordinary rejection is also fenced")
            }
            if stop.invalidateHistory && (stopped.posture || stopped.gate != .neutral) {
                detector.reset(at: 1.072 + lag)
            }
            publish(1.072 + lag, hand, stopped, override: stop)
            var readyAt: Double?
            // At90Hz,20/30ms-old observations can lag the render cutoff by
            // several frames. Re-invalidating transport is harmless, but
            // resetting an already-reset neutral output would move the cutoff
            // forever and starve all subsequent observations.
            for i in 1...12 {
                let observation = 1.073 + Double(i) / 90
                let now = observation + lag
                let neutral = sample(observation, false)
                let d = decision(neutral)
                if d.invalidateHistory && (neutral.posture || neutral.gate != .neutral) {
                    detector.reset(at: now)
                }
                publish(now, hand, neutral, override: d)
                check(!tick(now + 0.0001, hand), "lagged neutral recovery never replays canceled pull")
                check(sequence(now + 0.0001, Int32(hand)) == 1, "lagged recovery does not invent an edge")
                if neutral.gate == .ready && readyAt == nil { readyAt = now }
            }
            check(readyAt != nil, "neutral arming cannot be starved by delayed observations")
            check(readyAt.map { $0 - (1.072 + lag) < lag + 0.06 } == true,
                  "neutral catches up within lag plus bounded ordinary dwell")
            let dwell = sample(1.22, true)
            check(!dwell.pressed, "lagged fresh pull keeps ordinary dwell")
            publish(1.22 + lag, hand, dwell)
            let fresh = sample(1.231, true)
            check(fresh.pressed, "fresh pull works after lagged neutral recovery")
            publish(1.231 + lag, hand, fresh)
            check(sequence(1.24 + lag, Int32(hand)) == 2 && tick(1.24 + lag, hand),
                  "only a new pull fires after delayed cancellation recovery")
        } } }
    }
    static func main() {
        policyMatrix(); recognizerSequence(); hardCancellationSequence(); delayedNeutralRecovery()
        print("\(checks) firing policy/transport checks; \(failures) failures. No headset acceptance.")
        if failures != 0 { exit(1) }
    }
}
