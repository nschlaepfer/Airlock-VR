import Foundation
import simd

/// Airlock (Build 95): whether a Pew pull should hold the gun's aim (`KleptonHandPoseFilter`'s `aimReady`/`aimHold`).
/// A pull is the index finger closing: the hold starts as soon as an armed finger curls past `curlStart` and lasts while
/// it keeps closing or the shot is down. A finger that stops part-way and rests there is not a pull, so after
/// `stallTime` without closing further the hold lets go (the filter eases back) and only a fresh curl of `resumeRise`
/// beyond that resting point holds again. The same rule covers a relative re-arm that rests above `curlStart`.
struct KleptonAimPull {
    static let curlStart: Float = 0.3
    static let stallTime: Double = 0.12
    static let stillClosing: Float = 0.015
    static let resumeRise: Float = 0.05
    private var peak: Float = 0
    private var lastRise: Double = 0
    private var restingAt: Float?
    private var pulling = false

    mutating func reset() { self = .init() }

    /// `armed`: the Pew gate is ready, dwelling or pressed. `amount`: its measured index curl. `time`: observation time.
    mutating func update(posture: Bool, armed: Bool, pressed: Bool, amount: Float, at time: Double)
        -> (ready: Bool, hold: Bool) {
        guard posture && armed else { reset(); return (false, false) }
        guard amount > Self.curlStart || pressed else { reset(); return (true, false) }
        if !pulling && restingAt == nil { pulling = true; peak = amount; lastRise = time }
        if let rest = restingAt {
            // The resting point follows the finger down, so a re-curl after opening part-way counts from there.
            if amount >= rest + Self.resumeRise { restingAt = nil; pulling = true; peak = amount; lastRise = time }
            else { restingAt = min(rest, amount) }
        } else if amount > peak + Self.stillClosing {
            peak = amount; lastRise = time
        } else if !pressed && time - lastRise > Self.stallTime {
            restingAt = amount; pulling = false
        }
        if pressed || pulling { return (false, true) }
        return (true, false)
    }
}

// Filtering belongs to the control pose, not the finger skeleton. Slow motion
// is steadied, while deliberate fast motion gets a higher cutoff. A short
// pose latch covers a pinch's onset so the press does not steer its ray. It
// releases immediately for deliberate motion, a grip, or an opened pinch.
struct KleptonHandPoseFilter {
    private var last: (time: Double, rawP: SIMD3<Float>, rawQ: simd_quatf)?
    private var filteredP = SIMD3<Float>.zero
    private var filteredQ = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
    private var filteredVelocity = SIMD3<Float>.zero
    private var filteredAngularVelocity = SIMD3<Float>.zero
    private var pinching = false
    private var latch: (until: Double, position: SIMD3<Float>, orientation: simd_quatf)?
    private var lastContext:UInt64?
    // Airlock: the gun's aim through a Pew pull (aimReady / aimHold below).
    private var readyAim: (position: SIMD3<Float>, orientation: simd_quatf)?
    private var aimHeld: (position: SIMD3<Float>, orientation: simd_quatf, since: Double)?
    private var easeBack: (position: SIMD3<Float>, orientation: simd_quatf, start: Double)?
    /// Let go during this pull (a deliberate move, or held too long): stays let go until the finger opens.
    private var holdSpent = false
    /// How long the hand has been held (0 when not), for the shot log.
    private(set) var aimHeldFor: Double = 0
    /// Airlock (Build 99): a hands profile without the pose filter (`assists.poseFilter` false) publishes the tracked
    /// pose as it arrives: still validated, still under the aim hold, but neither smoothed nor latched on a pinch.
    var smoothing = true

    /// Airlock (Build 95): curling the index finger to fire rotates the whole hand, and with no hold on a Pew pull
    /// that rotation went straight into the shot ("the hand moves when I pull", Build 85). While the finger is
    /// straight and armed (`aimReady`) the filter remembers the aim; from the moment the curl starts until the finger
    /// opens again (`aimHold`) it holds that aim, then eases back to the tracked hand over `easeTime` instead of
    /// snapping, which is why the pinch latch below is kept off curl pulls. A deliberate move away from the held aim
    /// lets go at once, and so does a pull held longer than `maxHold`.
    static let holdEscapeAngle: Float = 0.35      // rad, ~20 degrees
    static let holdEscapeDistance: Float = 0.05   // m
    static let maxHold: Double = 0.6
    static let easeTime: Double = 0.12

    mutating func reset() { let keep = smoothing; self = .init(); smoothing = keep }

    mutating func update(position: SIMD3<Float>, orientation: simd_quatf,
                         pinchClosing: Bool, gripping: Bool, at time: Double, context:UInt64?=nil,
                         aimReady: Bool = false, aimHold: Bool = false)
        -> (position: SIMD3<Float>, orientation: simd_quatf)? {
        guard let tracked = updateTracked(position: position, orientation: orientation, pinchClosing: pinchClosing,
                                          gripping: gripping, at: time, context: context) else { return nil }
        return aimed(tracked, ready: aimReady, hold: aimHold && !gripping, at: time)
    }

    /// The Pew aim hold over the tracked control pose (see `aimReady`/`aimHold`).
    private mutating func aimed(_ tracked: (position: SIMD3<Float>, orientation: simd_quatf), ready: Bool, hold: Bool,
                                at time: Double) -> (position: SIMD3<Float>, orientation: simd_quatf) {
        func angle(_ a: simd_quatf, _ b: simd_quatf) -> Float { 2 * acos(min(1, abs(simd_dot(a.vector, b.vector)))) }
        if hold {
            if aimHeld == nil && !holdSpent {
                let base = readyAim ?? tracked
                aimHeld = (base.position, base.orientation, time)
                easeBack = nil
            }
            if let held = aimHeld {
                let deliberate = angle(held.orientation, tracked.orientation) > Self.holdEscapeAngle
                    || simd_distance(held.position, tracked.position) > Self.holdEscapeDistance
                if deliberate || time - held.since > Self.maxHold {
                    easeBack = (held.position, held.orientation, time)
                    aimHeld = nil
                    holdSpent = true
                    readyAim = nil
                } else {
                    aimHeldFor = time - held.since
                    return (held.position, held.orientation)
                }
            }
        } else {
            holdSpent = false
            if let held = aimHeld {
                easeBack = (held.position, held.orientation, time)
                aimHeld = nil
            }
        }
        aimHeldFor = 0
        if ready && !hold { readyAim = tracked } else if !hold && !ready { readyAim = nil }
        if let from = easeBack {
            let k = Float((time - from.start) / Self.easeTime)
            if k >= 1 || k < 0 { easeBack = nil; return tracked }
            let s = k * k * (3 - 2 * k)   // smoothstep: no jolt at either end
            return (from.position + (tracked.position - from.position) * s,
                    simd_slerp(from.orientation, tracked.orientation, s))
        }
        return tracked
    }

    private mutating func updateTracked(position: SIMD3<Float>, orientation: simd_quatf,
                                        pinchClosing: Bool, gripping: Bool, at time: Double, context:UInt64?)
        -> (position: SIMD3<Float>, orientation: simd_quatf)? {
        if context != lastContext {reset();lastContext=context}
        guard time.isFinite, position.x.isFinite, position.y.isFinite, position.z.isFinite,
              orientation.vector.x.isFinite, orientation.vector.y.isFinite,
              orientation.vector.z.isFinite, orientation.vector.w.isFinite,
              simd_length_squared(orientation.vector).isFinite,
              simd_length_squared(orientation.vector) > 0.25,
              simd_length_squared(orientation.vector) < 4 else { reset(); return nil }
        let q = simd_normalize(orientation)
        if !smoothing {
            filteredP = position; filteredQ = q; pinching = pinchClosing; latch = nil; last = (time, position, q)
            return (position, q)
        }
        if let old=last,time==old.time,position==old.rawP,
           q.vector==old.rawQ.vector || q.vector == -old.rawQ.vector {
            // The same pose can be consumed more than once. Reusing it must
            // not snap the filtered pose back to raw data or defeat the latch.
            // Control ownership can still change without a new pose sample.
            if pinchClosing && !pinching && !gripping {latch=(time+0.12,filteredP,filteredQ)}
            if !pinchClosing || gripping {latch=nil}
            pinching=pinchClosing
            return (filteredP,filteredQ)
        }
        guard let old = last, time > old.time, time - old.time <= 0.15,
              simd_distance(position, old.rawP) < 0.25 else {
            filteredP = position; filteredQ = q; pinching = pinchClosing; latch = nil
            filteredVelocity = .zero; filteredAngularVelocity = .zero
            last = (time, position, q)
            return (position, q)
        }
        let dt = Float(time - old.time)
        guard dt >= 0.0001 else { return (filteredP, filteredQ) }
        func alpha(_ cutoff: Float) -> Float { 1 - exp(-2 * .pi * cutoff * dt) }
        let rawVelocity = (position - old.rawP) / dt
        var delta = q * old.rawQ.inverse
        if delta.real < 0 { delta = simd_quatf(vector: -delta.vector) }
        let sine = simd_length(delta.imag)
        let rawAngularVelocity = sine > 0.00001
            ? delta.imag * (2 * atan2(sine, delta.real) / (sine * dt)) : .zero
        // Smooth the signed derivative before choosing a cutoff. Taking only
        // the magnitude makes alternating tracker noise look like fast intent.
        filteredVelocity += (rawVelocity - filteredVelocity) * alpha(2)
        filteredAngularVelocity += (rawAngularVelocity - filteredAngularVelocity) * alpha(2)
        let speed = simd_length(filteredVelocity)
        let angularSpeed = simd_length(filteredAngularVelocity)
        if pinchClosing && !pinching && !gripping {
            latch = (time + 0.12, filteredP, filteredQ)
        }
        if !pinchClosing || gripping { latch = nil }
        if let held = latch {
            // Treat q and -q as the same orientation. Bound the motion being
            // held as well as its duration: a deliberate retarget must not
            // stick for 120 ms and then jump to a distant target.
            let angularDisplacement = 2 * acos(min(1, abs(simd_dot(held.orientation.vector, q.vector))))
            if time >= held.until || angularDisplacement > 0.12
                || simd_distance(position, held.position) > 0.015 { latch = nil }
        }
        if let held = latch {
            filteredP = held.position; filteredQ = held.orientation
        } else {
            filteredP += (position - filteredP) * alpha(10 + min(speed, 5) * 12)
            filteredQ = simd_slerp(filteredQ, q, alpha(7 + min(angularSpeed, 20) * 3))
        }
        pinching = pinchClosing
        last = (time, position, q)
        return (filteredP, filteredQ)
    }
}
