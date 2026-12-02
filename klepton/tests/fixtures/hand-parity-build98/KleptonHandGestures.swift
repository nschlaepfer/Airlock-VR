// Local hand-controller mapping, adapted from ALVR's MIT hand_gestures.rs:
// alvr-org/ALVR@ebec107b7e5f81677fb9c631d239daf2110bf573.
// Pinch/curl controls and the thumb-on-curled-index virtual stick follow ALVR.
// This adaptation adds per-channel neutral arming, tracking-loss release,
// exclusive finger pinches and a calibrated anatomical stick frame for ARKit.
// Copyright (c) 2018-2019 polygraphene; (c) 2020-2024 alvr-org.
// Full license: licenses/ALVR.txt, included in the app's Licenses screen.
import Foundation
import simd

struct KleptonFingerSample {
    var base: SIMD3<Float>?
    var knuckle: SIMD3<Float>?
    var tip: SIMD3<Float>?
    // Same-frame observed PIP/DIP points; legacy samples leave these absent.
    var middle: SIMD3<Float>? = nil
    var distal: SIMD3<Float>? = nil
}

struct KleptonHandSample {
    var tracked = false
    var wrist: SIMD3<Float>?
    var thumb: SIMD3<Float>?
    var thumbBase: SIMD3<Float>?
    var thumbKnuckle: SIMD3<Float>?
    var indexMiddle: SIMD3<Float>?
    var indexDistal: SIMD3<Float>?
    // Index, middle, ring, little. Missing joints remain nil; never synthesized.
    var fingers = [KleptonFingerSample](repeating: .init(), count: 4)
    // Optional provenance from the same consumed frame. Nil means tracking
    // confidence was not supplied; it is not equivalent to fully tracked.
    var trackedJointMask: UInt32? = nil

    // Availability for startup guidance, not a new gesture or confidence gate.
    // Plausible inferred joints remain usable; joint tracking flags alone do
    // not make an occluded hand unavailable. Individual controls still apply
    // their existing geometric checks and neutral arming independently.
    var hasGestureJoints:Bool {
        func present(_ p:SIMD3<Float>?)->Bool {
            guard let p else{return false}
            return p.x.isFinite && p.y.isFinite && p.z.isFinite
        }
        guard tracked,fingers.count==4,present(wrist),present(thumb),
              present(thumbBase),present(thumbKnuckle),present(indexMiddle),present(indexDistal) else{return false}
        return fingers.allSatisfy{present($0.base) && present($0.knuckle) && present($0.tip)}
    }
}

// These explain the existing decision; they never grant or hold an action.
enum KleptonTriggerDiagnostic: String {
    case trackingLost = "tracking_lost", staleObservation = "stale_observation"
    case invalidClock = "invalid_clock", missingJoints = "missing_joints"
    case openToArm = "open_to_arm", ready, dwell, pressed
    case otherGesture = "other_gesture", virtualStick = "virtual_stick"
    case thumbClearance = "thumb_clearance", supportChanged = "support_changed"
}

struct KleptonGestureOutput {
    var trigger: Float = 0
    var triggerClosing = false
    var opticalFireMode=false
    var opticalFire=false
    var triggerDiagnostic: KleptonTriggerDiagnostic = .trackingLost
    var grip: Float = 0
    var primary = false
    var secondary = false
    var menu = false
    var stickClick = false
    var stickTouched = false
    var stick = SIMD2<Float>.zero

    func reservingTeleport(preserveGrip:Bool)->Self {
        .init(triggerDiagnostic:.otherGesture,grip:preserveGrip ? grip:0)
    }

    func rawButtons(hand: Int) -> UInt32 {
        var b: UInt32 = 0
        if primary { b |= hand == 0 ? 0x100 : 0x1 }
        if secondary { b |= hand == 0 ? 0x200 : 0x2 }
        if menu { b |= 0x100000 }
        if stickClick { b |= hand == 0 ? 0x400 : 0x4 }
        if trigger >= 0.75 { b |= hand == 0 ? 0x10000000 : 0x04000000 }
        if grip >= 0.75 { b |= hand == 0 ? 0x20000000 : 0x08000000 }
        if opticalFireMode {b |= 0x00400000}
        if opticalFireMode && opticalFire {b |= 0x00800000}
        return b
    }

    func rawTouches(hand: Int) -> UInt32 {
        rawButtons(hand: hand) | (stickTouched ? (hand == 0 ? 0x400 : 0x4) : 0)
    }
}

enum KleptonHandTriggerMode: String {
    case indexCurl = "index_curl"
    case pinch
    static let preferenceKey = "handTriggerMode"
    // Build 11's curl default failed the physical user test. Keep the known
    // pinch mapping until curl has real-hand calibration and acceptance data.
    static let defaultMode: Self = .pinch
    static func resolve(_ preference: String?) -> Self {
        Self(rawValue: preference ?? "") ?? defaultMode
    }
    static var selected: Self {
        resolve(UserDefaults.standard.string(forKey: preferenceKey))
    }
}

// A thumb-free trigger avoids intentionally performing visionOS's reserved
// palm-facing index pinch. This cannot disable or detect Apple's system menu.
// Point first; bend only the index. A changing grasp invalidates the arming
// posture, so closing a whole hand is not interpreted as firing a weapon.
private struct IndexCurlTrigger {
    private var support: [Float]?
    private var neutralSince: Double?
    private var candidateSince: Double?
    private var armed = false
    private var held = false

    mutating func update(curls: [Float?], thumbClear: Bool, at time: Double)
        -> (held: Bool, closing: Bool, diagnostic: KleptonTriggerDiagnostic) {
        guard thumbClear, curls.count == 4, curls.allSatisfy({ $0?.isFinite == true }) else {
            self = .init(); return (false, false, thumbClear ? .missingJoints : .thumbClearance)
        }
        let index = curls[0]!, other = curls[1...3].map { $0! }
        let changed = support.map { zip($0, other).contains(where: { abs($0 - $1) > 0.20 }) } ?? false
        if support == nil || changed {
            self = .init(); support = other
        }
        if !armed {
            if index <= 0.25 {
                if neutralSince == nil { neutralSince = time }
                if time - neutralSince! >= 0.04 { armed = true }
            } else { neutralSince = nil }
        }
        if index <= 0.40 { held = false; candidateSince = nil }
        else if armed && index >= 0.70 && !held {
            if candidateSince == nil { candidateSince = time }
            if time - candidateSince! >= 0.025 { held = true }
        } else if !held { candidateSince = nil }
        let reason: KleptonTriggerDiagnostic = held ? .pressed : !armed
            ? (changed ? .supportChanged : .openToArm) : candidateSince != nil ? .dwell : .ready
        return (held, armed && index > 0.40, reason)
    }
}

private struct GestureLatch {
    static let releaseThreshold:Float = 0.35
    var armed = false
    var held = false
    var candidateSince: TimeInterval?
    var lastValidAt: TimeInterval?
    var missingUntil: TimeInterval?

    mutating func expireMissing(at time:TimeInterval)->TimeInterval? {
        guard time.isFinite,let deadline=missingUntil,time>deadline else{return nil}
        self = .init();return deadline
    }

    mutating func update(_ value: Float?, at time: TimeInterval, delay: Double = 0.06,
                         missingGrace: Double = 0) -> Bool {
        guard let value, value.isFinite else {
            if held, let lastValidAt, time >= lastValidAt, time - lastValidAt <= missingGrace {
                missingUntil=lastValidAt+missingGrace;return true
            }
            self = .init(); return false
        }
        missingUntil=nil
        lastValidAt = time
        if value <= Self.releaseThreshold {
            armed = true; held = false; candidateSince = nil
        } else if armed && value >= 0.75 && !held {
            if candidateSince == nil { candidateSince = time }
            if time - candidateSince! >= delay { held = true }
        } else if !held { candidateSince = nil }
        return held
    }
}

// Native action availability only; never inferred equipment or intent. Epoch
// changes retain interruptions that recover between rendered observations.
struct KleptonSlideActionAvailability:Equatable {
    var available:Bool
    var epoch:UInt64
}

struct KleptonHandGestures {
    /// Airlock (Build 96): the right hand's thumb-to-little-finger pinch is the weapon selector (the game's
    /// ShowInventory, a right stick click on a controller). Thumb to open palm stayed the only way before, and from a
    /// gun grip the thumb meets the curled fingertips first (Reload, Eject) while the palm faces away from the cameras:
    /// controllers opened the selector 8 times in the first part of the Build 92 session, hands never did. Hold the
    /// pinch, move the hand onto a slot, let go. The sweep can hide the little finger for a moment, so a held selector
    /// survives `inventoryMissingGrace` without it, as a grip survives a hidden finger.
    static let inventoryMissingGrace: TimeInterval = 0.15
    /// Only while the right hand is the weapon hand: for a left-handed player the right stick click is the off hand's.
    var inventoryPinch = true
    let triggerMode: KleptonHandTriggerMode
    private var curlTrigger = IndexCurlTrigger()
    private var pinches = [GestureLatch](repeating: .init(), count: 4)
    private var gripLatch = GestureLatch()
    private var gripResetAfter:TimeInterval?
    private var thumbLatch = GestureLatch()
    private var pinchOwner: Int?
    private var lastTime: TimeInterval?
    private var stickArmed = false
    private var stickCandidate: TimeInterval?
    private var stickOrigin: SIMD2<Float>?
    private var stickSuppressed = false
    private var stickNeutralRequired = false
    private var slideAction:KleptonSlideActionAvailability?
    private var slideNeutralRequired=false
    private var slidePinchOwns=false
    // Geometric gesture thresholds use a common 70 mm palm width. The visible
    // skeleton, controller pose and throw distances retain physical metres.
    private(set) var handScale: Float = 1
    private var palmWidths = [Float]()
    private var sizeTime: TimeInterval?

    init(triggerMode: KleptonHandTriggerMode = .defaultMode) { self.triggerMode = triggerMode }

    mutating func reset() {
        let scale = handScale, widths = palmWidths
        let slide=slideAction,neutral=slideNeutralRequired || slideAction?.available==true
        let suppressed=stickSuppressed,stickNeutral=stickNeutralRequired || stickSuppressed
        self = .init(triggerMode: triggerMode)
        // Losing tracking must release inputs without forgetting hand size.
        handScale = scale; palmWidths = widths
        slideAction=slide;slideNeutralRequired=neutral
        stickSuppressed=suppressed;stickNeutralRequired=stickNeutral
    }
    // Context transitions affect only the middle-pinch channel. In particular,
    // a held ring-eject latch, grip and an already-active virtual stick survive.
    @discardableResult mutating func setSlideActionAvailability(_ next:KleptonSlideActionAvailability?)->Bool {
        guard slideAction != next else{return false}
        let resetMiddle=slideAction?.available==true || next?.available==true || slidePinchOwns
        slideAction=next
        guard resetMiddle else{return false}
        pinches[1] = .init()
        if pinchOwner==1 {pinchOwner=nil}
        slidePinchOwns=false;slideNeutralRequired=true
        return true
    }
    // Existing exclusive pinch winner; no new recognition or action is created.
    var selectedPinchFinger:Int? {pinchOwner}
    mutating func disarmStick(){stickArmed=false;stickCandidate=nil;stickOrigin=nil}
    // Externally qualified context may exclude movement, never manufacture a
    // hand pose or action. Both edges retire only stick/click state. Grip and
    // the independent pinch owners/latches are deliberately untouched.
    @discardableResult mutating func setStickSuppressed(_ next:Bool)->Bool {
        guard stickSuppressed != next else{return false}
        stickSuppressed=next;stickNeutralRequired=true
        disarmStick();thumbLatch = .init()
        return true
    }
    mutating func resetSelection() {
        pinches = .init(repeating:.init(),count:4);pinchOwner=nil
        thumbLatch = .init();curlTrigger = .init();disarmStick()
        slidePinchOwns=false;slideNeutralRequired = slideNeutralRequired || slideAction?.available==true
    }

    // Expiration is allowed on render ticks; new gesture evidence is not.
    // Keep a channel-local cutoff so a late pre-expiry open sample cannot
    // rearm a grip whose release has already been published.
    @discardableResult mutating func expireUncertainGrip(at time:TimeInterval)->Bool {
        guard let deadline=gripLatch.expireMissing(at:time) else{return false}
        gripResetAfter=max(gripResetAfter ?? -.infinity,deadline);return true
    }

    private func finite(_ p: SIMD3<Float>?) -> SIMD3<Float>? {
        guard let p, p.x.isFinite, p.y.isFinite, p.z.isFinite else { return nil }
        return p
    }

    private func midpoint(_ a: SIMD3<Float>?, _ b: SIMD3<Float>?) -> SIMD3<Float>? {
        guard let a = finite(a), let b = finite(b) else { return nil }
        return (a + b) * 0.5
    }

    private func proximity(_ a: SIMD3<Float>?, _ b: SIMD3<Float>?, closed: Float, open: Float) -> Float? {
        guard let a = finite(a), let b = finite(b) else { return nil }
        return max(0, min(1, (open - simd_distance(a, b)) / (open - closed)))
    }

    private mutating func normalized(_ input: KleptonHandSample, at time: TimeInterval) -> KleptonHandSample {
        if let index = finite(input.fingers[0].knuckle), let little = finite(input.fingers[3].knuckle),
           let middle = finite(input.fingers[1].knuckle), let wrist = finite(input.wrist) {
            let width = simd_distance(index, little), depth = simd_distance(middle, wrist)
            if (0.04...0.12).contains(width), (0.04...0.14).contains(depth) {
                palmWidths.append(width)
                if palmWidths.count > 9 { palmWidths.removeFirst() }
                let sorted = palmWidths.sorted(), target = min(1.5, max(0.65, sorted[sorted.count/2] / 0.07))
                if sizeTime == nil && palmWidths.count == 1 { handScale = target }
                else if let old = sizeTime, time > old {
                    // Slow scale adaptation plus a median prevents one bad
                    // knuckle or a little tremor from moving every threshold.
                    let dt = Float(min(time-old, 0.05))
                    handScale += (target-handScale) * (1-exp(-2 * .pi * 0.5 * dt))
                }
                sizeTime = time
            }
        }
        let origin = finite(input.wrist) ?? .zero
        func point(_ p: SIMD3<Float>?) -> SIMD3<Float>? {
            finite(p).map { ($0-origin)/handScale }
        }
        var result = input
        result.wrist = point(input.wrist); result.thumb = point(input.thumb)
        result.thumbBase=point(input.thumbBase);result.thumbKnuckle=point(input.thumbKnuckle)
        result.indexMiddle = point(input.indexMiddle); result.indexDistal = point(input.indexDistal)
        result.fingers = input.fingers.map { .init(base: point($0.base), knuckle: point($0.knuckle), tip: point($0.tip),
                  middle: point($0.middle), distal: point($0.distal)) }
        return result
    }

    mutating func update(_ sample: KleptonHandSample, hand: Int, at time: TimeInterval,
                         slideNeutralObservation:Bool=true,
                         stickNeutralObservation:Bool=true) -> KleptonGestureOutput {
        guard time.isFinite, sample.tracked, sample.fingers.count == 4 else {
            reset()
            return .init(triggerDiagnostic: !time.isFinite ? .invalidClock : !sample.tracked ? .trackingLost : .missingJoints)
        }
        if let lastTime, time <= lastTime || time - lastTime > 0.15 { reset() }
        lastTime = time
        let sample = normalized(sample, at: time)
        var out = KleptonGestureOutput()
        let curls = sample.fingers.map {
            proximity(midpoint($0.base, $0.knuckle), $0.tip, closed: 0.025, open: 0.07)
        }
        // A missing joint need not make release ambiguous. Even if every
        // missing finger were fully curled, the mean can already be below
        // the existing release threshold. Use that bound only to prove
        // neutral/release; never infer a new grasp from missing positions.
        let gripUpperBound=curls[1...3].reduce(Float(0)){$0+($1 ?? 1)}/3
        let gripValue: Float? = curls[1...3].allSatisfy({$0 != nil}) || gripUpperBound<=GestureLatch.releaseThreshold
            ? gripUpperBound:nil
        // A missing finger joint is different from a visible open hand. Ride
        // through a brief isolated occlusion; complete hand loss still resets
        // all channels above, and uncertain firing never gets this grace.
        expireUncertainGrip(at:time)
        let gripHeld:Bool
        if let cutoff=gripResetAfter,time<=cutoff {gripHeld=false}
        else {
            gripResetAfter=nil
            gripHeld=gripLatch.update(gripValue,at:time,missingGrace:0.08)
        }
        out.grip = gripHeld ? 1 : 0
        // Keep the ordinary virtual-stick early return allocation-equivalent:
        // the new priority needs only one scalar, not an extra pinch array.
        let middlePinch = slideAction?.available==true || slideNeutralRequired || slidePinchOwns
            ? proximity(sample.thumb,sample.fingers[1].tip,closed:0.025,open:0.05):nil
        if slideNeutralRequired,slideNeutralObservation,let middle=middlePinch,middle<=GestureLatch.releaseThreshold {
            slideNeutralRequired=false
        }
        if slidePinchOwns && (slideAction?.available != true || middlePinch==nil || middlePinch!<=GestureLatch.releaseThreshold) {
            slidePinchOwns=false
            if middlePinch==nil {slideNeutralRequired=true}
        }

        // ALVR's curled-hand joystick, using a basis measured from ARKit's
        // positions rather than assuming OpenXR's bone quaternion conventions.
        var stickContact: Bool?
        var stickPosition = SIMD2<Float>.zero
        if let center = midpoint(sample.indexMiddle, sample.indexDistal),
           let thumb = finite(sample.thumb), let wrist = finite(sample.wrist),
           let indexBase = finite(sample.fingers[0].knuckle),
           let littleBase = finite(sample.fingers[3].knuckle),
           let middleBase = finite(sample.fingers[1].knuckle),
           let indexCurl = curls[0], let gripValue {
            let across = (indexBase - littleBase) * (hand == 0 ? 1 : -1)
            let forward = middleBase - wrist
            if simd_length(across) > 0.01, simd_length(forward) > 0.01 {
                let x = simd_normalize(across)
                let yRaw = forward - x * simd_dot(forward, x)
                if simd_length(yRaw) > 0.01 {
                    let y = simd_normalize(yRaw), normal = simd_cross(x, y)
                    let delta = thumb - center
                    let height = simd_dot(delta, normal)
                    stickPosition = SIMD2(simd_dot(delta, x), simd_dot(delta, y))
                    stickContact = indexCurl >= 0.75 && gripValue > 0.5
                        // The thumb must rest above the curled index. A thumb
                        // touching a fingertip underneath it is a pinch, even
                        // while the other fingers are gripping an object.
                        && simd_length(delta) < 0.075 && height > 0.005 && height < 0.035
                }
            }
        }
        // Preserve the geometric observation before slide priority changes
        // stickContact below. An action override is not an observed release.
        let observedStickContact=stickContact
        if stickNeutralRequired,!stickSuppressed,stickNeutralObservation,observedStickContact == false {
            stickNeutralRequired=false
        }
        let stickExcluded=stickSuppressed || stickNeutralRequired
        // Explicit priority: a newly qualified, uniquely nearest full-contact
        // thumb-middle pinch on the action-enabled weapon hand owns slide
        // release before a NEW virtual stick. Reuse the existing 25 mm closed
        // distance. An established stick or another pinch owner always wins.
        // This intentionally chooses slide over a new stick initiated with
        // that same contact; it does not identify a held pistol or world wheel.
        if slideAction?.available==true,!slideNeutralRequired,stickOrigin==nil,
           pinches[1].armed,pinchOwner==nil || pinchOwner==1,
           let thumb=finite(sample.thumb),let middle=finite(sample.fingers[1].tip) {
            let distance=simd_distance(thumb,middle)
            if distance<=0.025,
               let index=finite(sample.fingers[0].tip),let ring=finite(sample.fingers[2].tip),let little=finite(sample.fingers[3].tip),
               distance<simd_distance(thumb,index),distance<simd_distance(thumb,ring),distance<simd_distance(thumb,little) {
                slidePinchOwns=true
            }
        }
        if slidePinchOwns {stickContact=false}
        else if slideNeutralRequired,stickOrigin==nil,pinchOwner==nil || pinchOwner==1,
                let middle=middlePinch,middle>GestureLatch.releaseThreshold {
            // A contact held through a context change may start neither a
            // slide press nor an unintended new stick while awaiting release.
            stickContact=nil
        }
        if stickExcluded {
            disarmStick()
        } else if stickContact == false {
            stickArmed = true; stickCandidate = nil; stickOrigin = nil
        } else if stickContact == nil {
            stickArmed = false; stickCandidate = nil; stickOrigin = nil
        } else if stickArmed {
            if stickCandidate == nil { stickCandidate = time }
            if time - stickCandidate! >= 0.10 {
                if stickOrigin == nil { stickOrigin = stickPosition }
                let raw = (stickPosition - stickOrigin!) / 0.025
                func axis(_ v: Float) -> Float {
                    if abs(v) <= 0.2 { return 0 }
                    return (v < 0 ? -1 : 1) * min(1, (abs(v) - 0.2) / 0.8)
                }
                out.stick = SIMD2(axis(raw.x), axis(raw.y))
                out.stickTouched = true
            }
        }

        // A fist on the virtual stick must not also fire, reload or click the
        // inventory. Require fresh neutral fingers after leaving stick mode.
        if !stickExcluded && stickContact == true {
            pinches = .init(repeating: .init(), count: 4)
            pinchOwner = nil; thumbLatch = .init(); curlTrigger = .init()
            out.triggerDiagnostic = .virtualStick
            return out
        }
        let values = sample.fingers.map { proximity(sample.thumb, $0.tip, closed: 0.025, open: 0.05) }
        let inventoryGrace = hand == 1 && inventoryPinch ? Self.inventoryMissingGrace : 0
        if let owner = pinchOwner, values[owner] == nil {
            let bridging = owner == 3 && pinches[3].held
                && pinches[3].lastValidAt.map { time >= $0 && time - $0 <= inventoryGrace } == true
            if !bridging { pinches = .init(repeating: .init(), count: 4); pinchOwner = nil }
        } else if let owner = pinchOwner, values[owner]! <= 0.35 { pinchOwner = nil }
        if pinchOwner == nil {
            pinchOwner = (0..<4).filter { (values[$0] ?? 0) >= 0.75 }
                .min { simd_distance(sample.thumb!, sample.fingers[$0].tip!)
                     < simd_distance(sample.thumb!, sample.fingers[$1].tip!) }
        }
        var held = [Bool](repeating: false, count: 4)
        for i in 0..<4 {
            // Do not arm a losing finger with a made-up zero: it must really
            // leave the thumb before it can cause an independent press.
            if i==1 && slideNeutralRequired {
                _ = pinches[i].update(nil,at:time)
            } else if pinchOwner != nil && pinchOwner != i && (values[i] ?? 0) > 0.35 {
                _ = pinches[i].update(nil, at: time)
            } else { held[i] = pinches[i].update(values[i], at: time, missingGrace: i == 3 ? inventoryGrace : 0) }
        }
        if triggerMode == .pinch {
            out.trigger = held[0] ? 1 : 0
            out.triggerClosing = (pinchOwner == nil || pinchOwner == 0) && (values[0] ?? 0) > 0.2
            out.triggerDiagnostic = held[0] ? .pressed : values[0] == nil ? .missingJoints
                : pinchOwner != nil && pinchOwner != 0 ? .otherGesture
                : !pinches[0].armed ? .openToArm : pinches[0].candidateSince != nil ? .dwell : .ready
        } else {
            // Keep the thumb clear of every fingertip. An intentional pinch
            // remains available to the OS, but cannot also shoot in curl mode.
            let thumbClear = sample.fingers.allSatisfy { finger in
                guard let thumb = finite(sample.thumb), let tip = finite(finger.tip) else { return false }
                return simd_distance(thumb, tip) >= 0.045
            }
            let trigger = curlTrigger.update(curls: curls, thumbClear: thumbClear, at: time)
            out.trigger = trigger.held ? 1 : 0
            out.triggerClosing = trigger.closing
            let jointsKnown = finite(sample.thumb) != nil && sample.fingers.allSatisfy { finite($0.tip) != nil }
            out.triggerDiagnostic = jointsKnown ? trigger.diagnostic : .missingJoints
        }
        out.secondary = held[1]
        out.primary = held[2]
        out.menu = hand == 0 && held[3]
        let palm = midpoint(sample.wrist, sample.fingers[1].knuckle)
        let thumbCurl = proximity(palm, sample.thumb, closed: 0.025, open: 0.065)
        if !stickExcluded {
            if pinchOwner != nil { _ = thumbLatch.update(nil, at: time) }
            else { out.stickClick = thumbLatch.update(thumbCurl, at: time, delay: 0.12) }
        }
        if hand == 1 && inventoryPinch && held[3] { out.stickClick = true }
        return out
    }
}

// Gesture decisions consume distinct, unpredicted ARKit observations. Repeated
// render frames cannot extend a stale observation's life or advance a dwell.
struct KleptonHandGestureStream {
    private var mapper: KleptonHandGestures
    private var observationTime: TimeInterval?
    private var renderTime: TimeInterval?
    private var output = KleptonGestureOutput()
    private var resetAfter:TimeInterval?
    private var selectionResetAfter:TimeInterval?
    private var slideContextResetAfter:TimeInterval?
    private var stickContextResetAfter:TimeInterval?
    // Pose publication and gesture input share observation validity, while
    // neutral rearming remains a separate control-only requirement.
    private(set) var hasCurrentPose=false
    var handScale: Float { mapper.handScale }
    var selectedPinchFinger:Int? {mapper.selectedPinchFinger}
    var inventoryPinch:Bool {get{mapper.inventoryPinch} set{mapper.inventoryPinch=newValue}}

    init(triggerMode: KleptonHandTriggerMode = .defaultMode) {
        mapper = KleptonHandGestures(triggerMode: triggerMode)
    }
    mutating func disarmStick() {
        mapper.disarmStick();output.stick = .zero;output.stickTouched=false;output.stickClick=false
    }

    // Teleport ownership and room recovery reset controls, not the person's
    // hand calibration. Samples from before this transition cannot rearm it.
    mutating func resetControls(at time:TimeInterval) {
        let times=[time,observationTime,renderTime,resetAfter].compactMap{$0}.filter{$0.isFinite}
        resetAfter=times.max()
        mapper.reset();observationTime=nil;renderTime=nil
        output = .init(triggerDiagnostic:.openToArm)
        selectionResetAfter=nil
    }
    // Teleport may reserve selection while a real grip continues. Do not
    // clear the grip latch or refresh its missing-joint deadline.
    mutating func resetSelection(at time:TimeInterval) {
        let times=[time,observationTime,renderTime,selectionResetAfter].compactMap{$0}.filter{$0.isFinite}
        selectionResetAfter=times.max();mapper.resetSelection()
        output = .init(triggerDiagnostic:.openToArm,grip:output.grip)
    }

    mutating func update(_ sample: KleptonHandSample, hand: Int, observedAt: TimeInterval,
                         now: TimeInterval, poseTracked: Bool,
                         slideAction:KleptonSlideActionAvailability?=nil,
                         stickSuppressed:Bool=false) -> KleptonGestureOutput {
        if mapper.setStickSuppressed(stickSuppressed) {
            let times=[now,observationTime,renderTime,resetAfter,stickContextResetAfter].compactMap{$0}.filter{$0.isFinite}
            stickContextResetAfter=times.max()
            // Stop already published movement even on a duplicate observation.
            // Do not turn this context transition into a pinch/grip reset.
            output.stick = .zero;output.stickTouched=false;output.stickClick=false
        }
        if mapper.setSlideActionAvailability(slideAction) {
            let times=[now,observationTime,slideContextResetAfter].compactMap{$0}.filter{$0.isFinite}
            slideContextResetAfter=times.max()
            // Even a duplicate ARKit observation must stop a cached middle
            // press immediately. Do not alter any other established channel.
            output.secondary=false
        }
        hasCurrentPose=false
        guard now.isFinite, observedAt.isFinite, poseTracked, sample.tracked,
              now-observedAt >= -0.02, now-observedAt <= 0.1 else {
            resetControls(at:now)
            let reason: KleptonTriggerDiagnostic = !now.isFinite || !observedAt.isFinite || now-observedAt < -0.02
                ? .invalidClock : !poseTracked || !sample.tracked ? .trackingLost : .staleObservation
            output = .init(triggerDiagnostic: reason); return output
        }
        hasCurrentPose=true
        if let cutoff=resetAfter {
            guard observedAt>cutoff else {
                output = .init(triggerDiagnostic:.openToArm);return output
            }
            resetAfter=nil
        }
        if let previous=renderTime, now<previous || now-previous>0.15 {
            if now<previous {hasCurrentPose=false}
            resetControls(at:now);return output
        }
        renderTime = now
        if let previous=observationTime, observedAt == previous {
            if mapper.expireUncertainGrip(at:now) {output.grip=0}
            return output
        }
        if let previous=observationTime, observedAt < previous {
            hasCurrentPose=false;resetControls(at:now)
            output = .init(triggerDiagnostic: .invalidClock); return output
        }
        observationTime = observedAt
        let slideNeutralObservation=slideContextResetAfter.map{observedAt>$0} ?? true
        let stickNeutralObservation=stickContextResetAfter.map{observedAt>$0} ?? true
        output = mapper.update(sample, hand: hand, at: observedAt,slideNeutralObservation:slideNeutralObservation,
                               stickNeutralObservation:stickNeutralObservation)
        if let cutoff=selectionResetAfter {
            if observedAt<=cutoff {
                mapper.resetSelection();output=output.reservingTeleport(preserveGrip:true)
            } else {selectionResetAfter=nil}
        }
        // A freshly delivered missing-joint observation can itself already
        // be past the hold deadline. It must not publish an expired grip.
        if mapper.expireUncertainGrip(at:now) {output.grip=0}
        return output
    }
}

// Velocity derived from successive tracked poses, not an accessory measurement.
// Reset across missing tracking, time discontinuities and implausible pose jumps.
// MARK: - Throw release assist (begin)

/// Airlock (Build 93): the speed a throw leaves with. People let go after the fastest part of the swing. In a
/// 17-minute controller session (2026-10-17), the hand peaked a median 105 ms before the grip opened and was moving at
/// 24% of that peak when it did, and the game throws with whatever velocity it is handed at release, so throws fell
/// short. For a moment after the grip opens this hands the game the fastest recent velocity instead, in that sample's
/// direction (with its spin); the pose and everything else stay as tracked. A slow release (a set-down, a drop) is
/// left alone. Hands look further back than controllers: noticing fingers open takes longer than a button.
struct KleptonThrowAssist {
    /// How far back to look for the peak, and how long after release to keep reporting it.
    var window: Double
    var hold: Double = 0.10
    /// Below this nothing counts as a throw (m/s).
    var minPeak: Float = 1.2
    /// Only when the swing was clearly faster than the hand is at release.
    var minGain: Float = 1.25

    static let controller = KleptonThrowAssist(window: 0.15)
    static let hand = KleptonThrowAssist(window: 0.20)

    struct Release: Equatable {
        var speedAtRelease: Float
        var assistedSpeed: Float
        var peakAgo: Double
    }

    private var history: [(t: Double, v: SIMD3<Float>, w: SIMD3<Float>)] = []
    private var gripped = false
    private var boost: (until: Double, v: SIMD3<Float>, w: SIMD3<Float>)?
    /// The last release, for the [throw] log line.
    private(set) var lastRelease: Release?

    init(window: Double) { self.window = window }

    mutating func reset() { history.removeAll(); gripped = false; boost = nil }

    /// This frame's tracked velocities in; the velocities to publish out.
    mutating func apply(linear: SIMD3<Float>, angular: SIMD3<Float>, gripping: Bool,
                        at t: Double) -> (linear: SIMD3<Float>, angular: SIMD3<Float>) {
        guard linear.x.isFinite, linear.y.isFinite, linear.z.isFinite else { return (linear, angular) }
        history.append((t, linear, angular))
        history.removeAll { t - $0.t > window }
        lastRelease = nil
        if gripped && !gripping {
            let now = simd_length(linear)
            if let peak = history.max(by: { simd_length($0.v) < simd_length($1.v) }) {
                let speed = simd_length(peak.v)
                if speed >= minPeak && speed >= now * minGain {
                    boost = (t + hold, peak.v, peak.w)
                    lastRelease = Release(speedAtRelease: now, assistedSpeed: speed, peakAgo: t - peak.t)
                } else {
                    lastRelease = Release(speedAtRelease: now, assistedSpeed: now, peakAgo: t - peak.t)
                }
            }
        }
        if gripping { boost = nil }  // grabbed again: back to tracked motion at once
        gripped = gripping
        if let b = boost {
            if t <= b.until { return (b.v, b.w) }
            boost = nil
        }
        return (linear, angular)
    }
}

// MARK: - Throw release assist (end)

// MARK: - Flick probe (begin)

/// Airlock (Build 97): what a gravity-glove pull looks like, for the logs. Controllers catch 74% of their pulls
/// (Build 92); whether hands fall short because the flick reaches the game too weak, too late, or not at all (tracking
/// lost mid-flick) decides the fix, so first measure it, the same way on both paths. A lock is the trigger (an index
/// pinch with hands) held without a grip, which is how the gloves are aimed; the probe watches the velocities actually
/// handed to the game and reports each lock when it ends. Nothing here changes what the game gets.
struct KleptonFlickProbe {
    /// Shorter locks are taps (a use, a menu press), not aimed pulls.
    var minLock: Double = 0.15

    struct Lock: Equatable {
        var held: Double
        var fastest: Float        // m/s
        var spin: Float           // rad/s, the fastest during the lock
        var fastestAfter: Double  // s from the lock starting
        var lostFrames: Int
        var frames: Int
    }

    private var since: Double?
    private var fastest: Float = 0, spin: Float = 0, fastestAt: Double = 0
    private var lost = 0, frames = 0

    mutating func reset() { since = nil }

    /// Every frame: is the lock held, the velocities handed to the game, and whether the hand was tracked. Returns the
    /// finished lock on the frame it ends.
    mutating func update(locked: Bool, linear: SIMD3<Float>, angular: SIMD3<Float>, tracked: Bool,
                         at t: Double) -> Lock? {
        if locked {
            if since == nil { since = t; fastest = 0; spin = 0; fastestAt = t; lost = 0; frames = 0 }
            frames += 1
            if !tracked { lost += 1; return nil }
            let v = simd_length(linear), w = simd_length(angular)
            if v.isFinite && v > fastest { fastest = v; fastestAt = t }
            if w.isFinite && w > spin { spin = w }
            return nil
        }
        guard let start = since else { return nil }
        since = nil
        guard t - start >= minLock else { return nil }
        return Lock(held: t - start, fastest: fastest, spin: spin, fastestAfter: fastestAt - start,
                    lostFrames: lost, frames: frames)
    }
}

// MARK: - Flick probe (end)

struct KleptonHandMotion {
    private var previous: (SIMD3<Float>, simd_quatf, TimeInterval)?
    private var velocity = SIMD3<Float>.zero
    private var angularVelocity = SIMD3<Float>.zero
    private var motionKnown=false
    private var lastContext:UInt64?
    mutating func reset() { previous = nil; velocity = .zero;angularVelocity = .zero;motionKnown=false;lastContext=nil }
    mutating func update(position: SIMD3<Float>, orientation: simd_quatf, at time: TimeInterval, context:UInt64?=nil)
        -> (linear: SIMD3<Float>, angular: SIMD3<Float>, known:Bool) {
        let norm=simd_length_squared(orientation.vector)
        guard time.isFinite,position.x.isFinite,position.y.isFinite,position.z.isFinite,
              norm.isFinite,norm>0.25,norm<4 else {reset();return (.zero,.zero,false)}
        let orientation=simd_normalize(orientation)
        // A room-origin correction is not physical hand motion. Reset before
        // deriving either velocity; ordinary movement keeps the same context.
        if context != lastContext {reset();lastContext=context}
        let old = previous
        if let old,time==old.2,position==old.0,
           orientation.vector==old.1.vector || orientation.vector == -old.1.vector {
            // Preserve the measured sample across duplicate consumers; zero
            // velocity would falsely turn a moving release into a stationary one.
            return (velocity,angularVelocity,motionKnown)
        }
        previous = (position, orientation, time)
        guard let old, time > old.2, time - old.2 <= 0.15 else {
            velocity = .zero;angularVelocity = .zero;motionKnown=false; return (.zero, .zero,false)
        }
        let dt = Float(time - old.2)
        let v = (position - old.0) / dt
        guard v.x.isFinite, v.y.isFinite, v.z.isFinite, simd_length(v) <= 8 else {
            velocity = .zero;angularVelocity = .zero;motionKnown=false; return (.zero, .zero,false)
        }
        let delta = orientation * old.1.inverse
        var angle = delta.angle
        if angle > .pi { angle -= 2 * .pi }
        var angular = abs(angle) > 0.0001 ? delta.axis * (angle / dt) : .zero
        motionKnown=angular.x.isFinite && angular.y.isFinite && angular.z.isFinite && simd_length(angular)<=30
        if !motionKnown {
            angular = .zero
        }
        velocity = velocity * 0.5 + v * 0.5
        angularVelocity=angular
        return (velocity, angularVelocity,motionKnown)
    }
}

extension KleptonHandSample {
    init(joints: KleptonHandJoints) {
        self.init()
        tracked = joints.valid & 2 != 0
        trackedJointMask = joints.tracked
        wrist = joints.point(1); thumb = joints.point(5);thumbBase=joints.point(2);thumbKnuckle=joints.point(3)
        indexMiddle = joints.point(8); indexDistal = joints.point(9)
        fingers = [6,11,16,21].map { .init(base:joints.point($0),knuckle:joints.point($0+1),tip:joints.point($0+4),
                  middle:joints.point($0+2),distal:joints.point($0+3)) }
    }
}

#if os(visionOS)
import ARKit
extension KleptonHandSample {
    init(anchor: HandAnchor?) { self.init(joints: KleptonTrackedHand.frame(anchor)) }
}
#endif
