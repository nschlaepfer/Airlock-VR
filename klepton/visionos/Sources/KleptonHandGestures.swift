// Local hand-controller mapping, adapted from ALVR's MIT hand_gestures.rs:
// alvr-org/ALVR@ebec107b7e5f81677fb9c631d239daf2110bf573.
// Pinch/curl controls and the thumb-on-curled-index virtual stick follow ALVR.
// This adaptation adds per-channel neutral arming, tracking-loss release,
// exclusive finger pinches and a calibrated anatomical stick frame for ARKit.
// Copyright (c) 2018-2019 polygraphene; (c) 2020-2024 alvr-org.
// Full license: licenses/ALVR.txt, included in the app's Licenses screen.
import Foundation
import simd
import CryptoKit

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

    /// Airlock (Build 99): a gesture the profile maps to this Touch control has been recognized. The trigger, the grip
    /// and the stick have their own channels in the mapper; `selector` is the stick click on the weapon hand only.
    mutating func press(_ control: KleptonHandsProfile.Control, selector: Bool) {
        switch control {
        case .primary: primary = true
        case .secondary: secondary = true
        case .menu: menu = true
        case .stickClick: stickClick = true
        case .selector: if selector { stickClick = true }
        case .none, .trigger, .grip, .stick: break
        }
    }

    /// Airlock (Build 99): the controls one hand publishes after its gun curl's delivery decision (`opticalFire`, from
    /// KleptonFireDeliveryPolicy). With the alyx.opticalFire helper (`opticalFireMode`) the press rides the optical
    /// bits, which the shim hands to Alyx's Fire action alone, and this changes nothing. Without it an admitted press is
    /// the trigger itself, trigger 1 and its raw bit and never 0x400000/0x800000, so the game's own trigger binding
    /// fires. Called after both delivery checks: the policy counts a held trigger as a competing control.
    func publishingGunCurl() -> KleptonGestureOutput {
        guard !opticalFireMode, opticalFire else { return self }
        var out = self
        out.trigger = 1
        return out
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
    /// The stock press (after the dwell). Airlock (Build 100): named for the catch window, which treats a close this
    /// firm as a press whether or not it is still moving.
    static let pressThreshold:Float = 0.75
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
        } else if armed && value >= Self.pressThreshold && !held {
            if candidateSince == nil { candidateSince = time }
            if time - candidateSince! >= delay { held = true }
        } else if !held { candidateSince = nil }
        return held
    }

    /// Airlock (Build 100): a press decided elsewhere (the catch assist's looser close, KleptonCatchWindow), held from
    /// `time` exactly as if this latch had pressed then: it releases at the same threshold and rides a hidden finger for
    /// the same grace.
    mutating func press(at time: TimeInterval) {
        armed = true; held = true; candidateSince = nil; lastValidAt = time; missingUntil = nil
    }
}

/// Airlock (Build 100): one catch-assist window on one hand (KleptonCatchAssist opens it, KleptonHandGestures runs it)
/// and, once it ends, what came of it: the `[catch]` line. Opened when a gravity-glove lock is let go; inside it the grip
/// also presses on a looser close (`closeCurl` after `dwellMs`, instead of 0.75 after the stock dwell), once, only after
/// the hand has opened again (curl 0.35 or less) since the window opened, and only on a close that is still moving
/// (`minCloseRate` across the dwell) or already firm (0.75): a hand that settles part-way while the object is still in
/// flight does not press then, so the close that meets the object is still a fresh press. A grip it pressed is held at
/// least `minAssistedHold`, then like any grip; the window ends when that hold does (or `holdReportCap` after the press,
/// for the report).
struct KleptonCatchWindow: Equatable {
    /// The lock the pull was made with: a fist (the grip) or a pinch (the trigger without the grip).
    enum Source: String { case fist, pinch }
    /// `assisted`: the looser close pressed the grip. `stock`: the stock press came first (the window changed nothing).
    /// `expired`: no grip in the window. `replaced`: a newer pull opened another. The rest cancel it: `lost` (tracking
    /// lost, a stale or out-of-order observation, a stall), `reset` (the controls were reset: teleport, room, blocked
    /// input), `selection` (teleport reserved the hand), `role` (the hand stopped being one the assist serves).
    enum End: String { case assisted, stock, expired, replaced, lost, reset, selection, role }
    /// Airlock (Build 100 review): a close below 0.75 presses only while it still rises this fast (curl per second,
    /// measured from where the dwell started to the press), so a hand hovering at 0.55-0.7 never presses.
    static let minCloseRate: Float = 3
    /// The shortest hold a window's press gets: a small dip of a press made at 0.55 (0.2 above the release, half the
    /// stock band) must not drop a caught object within a frame or two.
    static let minAssistedHold = 0.15
    /// After this long an assisted hold still held is reported as held at least this long, and the window ends.
    static let holdReportCap = 1.0
    var source: Source
    /// How long the lock was held (s) and the hand's fastest speed for it (m/s).
    var lockHeld: Double, peak: Float
    /// The peak's direction (KleptonCatchAssist.Opening): its share toward the head (nil without a head pose) and up.
    var towardHead: Float?, up: Float?
    /// Observation times: when the lock was let go, and when the looser press stops being available.
    var opened: Double, until: Double
    var armed = false
    var candidateSince: Double?, candidateCurl: Float?
    var assistedAt: Double?, assistedCurl: Float?
    /// How long the assisted grip was held (`heldCapped`: still held after `holdReportCap`).
    var assistedHeld: Double?
    var heldCapped = false
    /// When the stock press happened: first (`stock`), or, after an assisted press, when the stock latch would have
    /// pressed in that same hold. `stockSettled` says whether that is known (false: the window was cancelled first).
    var stockAt: Double?, stockCurl: Float?
    var stockSettled = false
    var end: End?
    var endedAt: Double?

    init(source: Source, lockHeld: Double, peak: Float, towardHead: Float? = nil, up: Float? = nil, opened: Double,
         until: Double) {
        self.source = source; self.lockHeld = lockHeld; self.peak = peak; self.towardHead = towardHead; self.up = up
        self.opened = opened; self.until = until
    }

    /// What a `[catch]` line says first: the hand, the lock, and its peak (with the peak's direction when known).
    static func lockText(hand: Int, source: Source, lockHeld: Double, peak: Float, towardHead: Float?, up: Float?) -> String {
        var s = String(format: "%@ %@ lock %.2f s, peak %.2f m/s", hand == 0 ? "L" : "R", source.rawValue, lockHeld, peak)
        if let up {
            s += " (head " + (towardHead.map { String(format: "%+.2f", $0) } ?? "?") + String(format: ", up %+.2f)", up)
        }
        return s
    }

    /// The `[catch]` line's text (after the tag), at `now` on the observation clock: what opened the window, then the
    /// grip (`assisted` or `stock`, seconds after the window opened, and the curl that pressed) with, for an assisted
    /// press, how long it was held and when the stock press would have come (`never` in that hold; `unknown` when
    /// cancelled first), or why there was none; and how long ago the window opened, which places it on the boot log's
    /// clock. tools/session_scorecard.py parses it.
    func logLine(hand: Int, now: Double) -> String {
        var s = Self.lockText(hand: hand, source: source, lockHeld: lockHeld, peak: peak, towardHead: towardHead, up: up)
            + ": "
        switch end {
        case .assisted?:
            s += String(format: "assisted grip +%.2f s (curl %.2f)", (assistedAt ?? opened) - opened, assistedCurl ?? 0)
            if let assistedHeld { s += String(format: " held %.2f%@ s", assistedHeld, heldCapped ? "+" : "") }
            s += ", stock " + (!stockSettled ? "unknown" : stockAt.map { String(format: "+%.2f s", $0 - opened) } ?? "never")
        case .stock?:
            s += String(format: "stock grip +%.2f s (curl %.2f)", (stockAt ?? opened) - opened, stockCurl ?? 0)
        case .expired?, .replaced?:
            s += "no grip, \(end!.rawValue)"
        default:
            s += "no grip, cancelled (\(end?.rawValue ?? "unknown"))"
        }
        if end != .assisted && end != .stock, let endedAt { s += String(format: " +%.2f s", max(0, endedAt - opened)) }
        return s + String(format: "; opened %.2f s ago", max(0, now - opened))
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
    /// Airlock (Build 99): which Touch control each gesture drives, and the distances and times that recognize the
    /// gestures, from the session's hands profile. The defaults are `.alyx`'s, which are the literals this mapper had
    /// through Build 98 (`inventoryMissingGrace` above among them).
    let gestures: KleptonHandsProfile.Gestures
    let tuning: KleptonHandsProfile.Tuning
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
    /// Airlock (Build 100): the catch assist (`assists.catch`, nil when the profile has none): the open window, the stock
    /// latch's own verdict through a hold the window pressed (for the report only), whether the grip held now is the
    /// window's press, and the finished windows waiting for their `[catch]` line. Nothing here acts without a window,
    /// and only KleptonCatchAssist's caller opens one (KleptonControllers).
    let catchAssist: KleptonHandsProfile.CatchAssist?
    private(set) var catchWindow: KleptonCatchWindow?
    private var catchShadow = GestureLatch()
    private(set) var gripAssisted = false
    private var catchReports: [KleptonCatchWindow] = []
    static let catchReportLimit = 8

    init(triggerMode: KleptonHandTriggerMode = .defaultMode, profile: KleptonHandsProfile = .alyx) {
        self.init(triggerMode: triggerMode, gestures: profile.gestures, tuning: profile.thresholds.tuning,
                  catchAssist: profile.assists.catch)
    }
    private init(triggerMode: KleptonHandTriggerMode, gestures: KleptonHandsProfile.Gestures,
                 tuning: KleptonHandsProfile.Tuning, catchAssist: KleptonHandsProfile.CatchAssist?) {
        self.triggerMode = triggerMode; self.gestures = gestures; self.tuning = tuning; self.catchAssist = catchAssist
    }

    mutating func reset() {
        endCatchWindow(.reset, at: lastTime)
        let reports = catchReports
        let scale = handScale, widths = palmWidths
        let slide=slideAction,neutral=slideNeutralRequired || slideAction?.available==true
        let suppressed=stickSuppressed,stickNeutral=stickNeutralRequired || stickSuppressed
        self = .init(triggerMode: triggerMode, gestures: gestures, tuning: tuning, catchAssist: catchAssist)
        // Losing tracking must release inputs without forgetting hand size.
        handScale = scale; palmWidths = widths
        slideAction=slide;slideNeutralRequired=neutral
        stickSuppressed=suppressed;stickNeutralRequired=stickNeutral
        catchReports = reports
    }

    /// Airlock (Build 100): KleptonCatchAssist saw a gravity-glove lock let go at `time` (that observation's time): open
    /// a window in which this hand's grip also presses on the looser close, once. A window that has not pressed yet is
    /// replaced. Nothing without the profile's catch assist, on a bad clock, or while the grip is held: a held grip is
    /// never pressed again, released or shortened.
    mutating func openCatchWindow(_ opening: KleptonCatchAssist.Opening, at time: TimeInterval) {
        guard let catchAssist, time.isFinite else { return }
        endCatchWindow(.replaced, at: time)
        guard !gripLatch.held else { return }
        catchWindow = .init(source: opening.source, lockHeld: opening.lockHeld, peak: opening.peak,
                            towardHead: opening.towardHead, up: opening.up, opened: time, until: time + catchAssist.windowS)
    }

    /// Ends the open window, if any, with `end`; a window that already pressed ends as `assisted` whatever cancels it
    /// (its stock comparison then stays unknown, and its hold is counted to `time`). Its report waits in
    /// `takeCatchReports`.
    mutating func endCatchWindow(_ end: KleptonCatchWindow.End, at time: TimeInterval?) {
        guard var window = catchWindow else { return }
        catchWindow = nil
        window.end = window.assistedAt != nil ? .assisted : end
        window.endedAt = time.flatMap { $0.isFinite ? $0 : nil }
        if let pressed = window.assistedAt, window.assistedHeld == nil {
            window.assistedHeld = max(0, (window.endedAt ?? pressed) - pressed)
        }
        if catchReports.count < Self.catchReportLimit { catchReports.append(window) }
    }

    /// The windows that ended since the last call, oldest first (at most `catchReportLimit` between calls).
    mutating func takeCatchReports() -> [KleptonCatchWindow] {
        guard !catchReports.isEmpty else { return [] }
        defer { catchReports.removeAll() }
        return catchReports
    }

    /// Airlock (Build 100): one observation of an open catch window. `held` is the stock latch's decision this
    /// observation, `value` the grip value and `curls` the fingers'; `cut` is a released grip's late-sample cutoff
    /// (`gripResetAfter`). Returns the grip to publish. It only ever presses: once, after the hand has opened again since
    /// the window opened, when the grip value reaches `closeCurl` (or, with one finger hidden, the other two reach
    /// `twoFingerCurl`) for `dwellMs` and across that dwell either still rises at `minCloseRate` or is as firm as a stock
    /// press. From that press on the stock latch holds and releases the grip as it does any press (fed the two visible
    /// fingers while one is hidden), except that it is held at least `minAssistedHold`; a shadow of the stock latch
    /// records when the stock press would have come in the same hold. The window ends with that hold.
    private mutating func catchStep(_ held: Bool, value: Float?, curls: [Float?], cut: Bool, at time: TimeInterval) -> Bool {
        guard var window = catchWindow, let catchAssist else { return held }
        let visible = curls[1...3].compactMap { $0 }
        if let pressed = window.assistedAt {
            if window.stockAt == nil,
               catchShadow.update(value, at: time, delay: tuning.dwell, missingGrace: tuning.gripGrace) {
                window.stockAt = time; window.stockCurl = value; window.stockSettled = true
            }
            var held = held
            // Too soon to let go of the window's press: a dip of the fingers, not a hand opened to drop what it caught.
            if !held && !cut && (value != nil || visible.count == 2) && time - pressed < KleptonCatchWindow.minAssistedHold {
                gripLatch.press(at: time); held = true
            }
            if !held || time - pressed >= KleptonCatchWindow.holdReportCap {
                window.stockSettled = true; window.assistedHeld = time - pressed; window.heldCapped = held
                catchWindow = window; endCatchWindow(.assisted, at: time)
                return held
            }
            catchWindow = window
            return true
        }
        if held {
            window.stockAt = time; window.stockCurl = value; catchWindow = window
            endCatchWindow(.stock, at: time); return true
        }
        guard time <= window.until else { endCatchWindow(.expired, at: window.until); return false }
        guard !cut else { return false }
        let closing = value ?? (visible.count == 2 ? (visible[0] + visible[1]) / 2 : nil)
        let threshold = value == nil ? catchAssist.twoFingerCurl : catchAssist.closeCurl
        if let value, value <= GestureLatch.releaseThreshold {
            window.armed = true; window.candidateSince = nil; window.candidateCurl = nil
        } else if window.armed, let closing, closing >= threshold {
            if window.candidateSince == nil { window.candidateSince = time; window.candidateCurl = closing }
            let dwelt = time - window.candidateSince!
            if dwelt >= catchAssist.dwellMs / 1000 {
                let rise = Double(closing - (window.candidateCurl ?? closing))
                if closing >= GestureLatch.pressThreshold
                    || (dwelt > 0 && rise >= Double(KleptonCatchWindow.minCloseRate) * dwelt) {
                    catchShadow = gripLatch
                    gripLatch.press(at: time)
                    gripAssisted = true
                    window.assistedAt = time; window.assistedCurl = closing
                    window.candidateSince = nil; window.candidateCurl = nil
                    catchWindow = window
                    return true
                }
                // Settled part-way: not a press. The next dwell is measured from here.
                window.candidateSince = time; window.candidateCurl = closing
            }
        } else { window.candidateSince = nil; window.candidateCurl = nil }
        catchWindow = window
        return false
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
        endCatchWindow(.selection, at: lastTime)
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
            endCatchWindow(.lost, at: lastTime)
            reset()
            return .init(triggerDiagnostic: !time.isFinite ? .invalidClock : !sample.tracked ? .trackingLost : .missingJoints)
        }
        if let lastTime, time <= lastTime || time - lastTime > 0.15 { endCatchWindow(.lost, at: lastTime); reset() }
        lastTime = time
        let sample = normalized(sample, at: time)
        var out = KleptonGestureOutput()
        // Airlock (Build 99): this hand's row of the profile's gesture table (Touch has a left and a right layout).
        let map = hand == 0 ? gestures.left : gestures.right
        let curls = sample.fingers.map {
            proximity(midpoint($0.base, $0.knuckle), $0.tip, closed: tuning.curlClosed, open: tuning.curlOpen)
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
        var gripHeld:Bool
        let gripCut:Bool
        if let cutoff=gripResetAfter,time<=cutoff {gripHeld=false;gripCut=true}
        else {
            gripResetAfter=nil;gripCut=false
            // Airlock (Build 100 review): a grip a catch window pressed rides one hidden finger on the two it can see,
            // as it was pressed; otherwise (and always without a window's press) the latch reads the stock grip value.
            var latchValue=gripValue
            if latchValue==nil && gripAssisted {
                let seen=curls[1...3].compactMap{$0}
                if seen.count==2 {latchValue=(seen[0]+seen[1])/2}
            }
            gripHeld=gripLatch.update(latchValue,at:time,delay:tuning.dwell,missingGrace:tuning.gripGrace)
        }
        // Airlock (Build 100): inside a catch window the grip also presses on a looser close (catchStep). Without a
        // window, which only the catch assist opens, this is the grip as it always was.
        if catchWindow != nil {gripHeld=catchStep(gripHeld,value:gripValue,curls:curls,cut:gripCut,at:time)}
        if !gripHeld {gripAssisted=false}
        out.grip = gripHeld && map.fingersCurl == .grip ? 1 : 0
        // Keep the ordinary virtual-stick early return allocation-equivalent:
        // the new priority needs only one scalar, not an extra pinch array.
        let middlePinch = slideAction?.available==true || slideNeutralRequired || slidePinchOwns
            ? proximity(sample.thumb,sample.fingers[1].tip,closed:tuning.pinchClosed,open:tuning.pinchOpen):nil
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
        // Airlock (Build 99): a profile can turn the virtual stick off for a hand (the fist it needs is a full-fist
        // grab in grab-heavy games). The posture then reads as no contact, so neutral rearming still completes.
        if map.thumbOnIndex != .stick && stickContact == true { stickContact = false }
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
            if distance<=tuning.pinchClosed,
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
            if time - stickCandidate! >= tuning.stickArm {
                if stickOrigin == nil { stickOrigin = stickPosition }
                let raw = (stickPosition - stickOrigin!) / tuning.stickRange
                let deadzone = tuning.deadzone, span = tuning.stickSpan
                func axis(_ v: Float) -> Float {
                    if abs(v) <= deadzone { return 0 }
                    return (v < 0 ? -1 : 1) * min(1, (abs(v) - deadzone) / span)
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
        let values = sample.fingers.map { proximity(sample.thumb, $0.tip, closed: tuning.pinchClosed, open: tuning.pinchOpen) }
        // Airlock (Build 99): the selector's grace follows the table (the right little pinch through Build 98).
        let selectorGrace = inventoryPinch ? tuning.inventoryGrace : 0
        func grace(_ finger: Int) -> TimeInterval { map.pinch(finger) == .selector ? selectorGrace : 0 }
        if let owner = pinchOwner, values[owner] == nil {
            let bridging = map.pinch(owner) == .selector && pinches[owner].held
                && pinches[owner].lastValidAt.map { time >= $0 && time - $0 <= grace(owner) } == true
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
            } else { held[i] = pinches[i].update(values[i], at: time, delay: tuning.dwell, missingGrace: grace(i)) }
        }
        if triggerMode == .pinch {
            // The finger the table gives the trigger: the index in every profile so far.
            if let f = map.triggerFinger {
                out.trigger = held[f] ? 1 : 0
                out.triggerClosing = (pinchOwner == nil || pinchOwner == f) && (values[f] ?? 0) > 0.2
                out.triggerDiagnostic = held[f] ? .pressed : values[f] == nil ? .missingJoints
                    : pinchOwner != nil && pinchOwner != f ? .otherGesture
                    : !pinches[f].armed ? .openToArm : pinches[f].candidateSince != nil ? .dwell : .ready
            } else { out.triggerDiagnostic = .otherGesture }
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
        let palm = midpoint(sample.wrist, sample.fingers[1].knuckle)
        let thumbCurl = proximity(palm, sample.thumb, closed: 0.025, open: 0.065)
        if !stickExcluded {
            if pinchOwner != nil { _ = thumbLatch.update(nil, at: time) }
            else if thumbLatch.update(thumbCurl, at: time, delay: 0.12) { out.press(map.thumbToPalm, selector: inventoryPinch) }
        }
        // Airlock (Build 99): the other pinches through the profile's table. Build 98's, which `.alyx` keeps: middle
        // B/Y, ring A/X, little Menu on the left and the weapon selector (stick click, weapon hand only) on the right.
        for i in 0..<4 where held[i] { out.press(map.pinch(i), selector: inventoryPinch) }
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

    init(triggerMode: KleptonHandTriggerMode = .defaultMode, profile: KleptonHandsProfile = .alyx) {
        mapper = KleptonHandGestures(triggerMode: triggerMode, profile: profile)
    }
    mutating func disarmStick() {
        mapper.disarmStick();output.stick = .zero;output.stickTouched=false;output.stickClick=false
    }

    /// Airlock (Build 100): the catch assist's window on this hand (KleptonHandGestures.openCatchWindow), opened at the
    /// release's observation time; it acts on the observations after it. Every reset below ends it.
    mutating func openCatchWindow(_ opening: KleptonCatchAssist.Opening, at time: TimeInterval) {
        mapper.openCatchWindow(opening, at: time)
    }
    mutating func cancelCatchWindow(_ end: KleptonCatchWindow.End) { mapper.endCatchWindow(end, at: observationTime) }
    mutating func takeCatchReports() -> [KleptonCatchWindow] { mapper.takeCatchReports() }
    var catchWindow: KleptonCatchWindow? { mapper.catchWindow }
    /// Whether the grip held now was pressed by a catch window (until it releases).
    var gripAssisted: Bool { mapper.gripAssisted }
    /// Airlock (Build 100 review): whether the controls were reset (resetControls: a stall, a stale or out-of-order
    /// observation, teleport, room, an input revision) since the last call. A reset drops a held grip while the pose can
    /// stay current, so KleptonCatchAssist must not read that drop as a lock let go.
    mutating func takeControlsReset() -> Bool {
        defer { controlsResetPending = false }
        return controlsResetPending
    }
    private var controlsResetPending = false

    // Teleport ownership and room recovery reset controls, not the person's
    // hand calibration. Samples from before this transition cannot rearm it.
    mutating func resetControls(at time:TimeInterval) {
        let times=[time,observationTime,renderTime,resetAfter].compactMap{$0}.filter{$0.isFinite}
        resetAfter=times.max();controlsResetPending=true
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
            mapper.endCatchWindow(.lost, at: observationTime)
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
            mapper.endCatchWindow(.lost, at: observationTime)
            resetControls(at:now);return output
        }
        renderTime = now
        if let previous=observationTime, observedAt == previous {
            if mapper.expireUncertainGrip(at:now) {output.grip=0}
            return output
        }
        if let previous=observationTime, observedAt < previous {
            mapper.endCatchWindow(.lost, at: observationTime)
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
    var hold: Double
    /// Below this nothing counts as a throw (m/s).
    var minPeak: Float
    /// Only when the swing was clearly faster than the hand is at release.
    var minGain: Float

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

    /// Airlock (Build 99): a hands profile's `assists.throw` sets all four; the defaults are Build 93's.
    init(window: Double, hold: Double = 0.10, minPeak: Float = 1.2, minGain: Float = 1.25) {
        self.window = window; self.hold = hold; self.minPeak = minPeak; self.minGain = minGain
    }

    mutating func reset() { history.removeAll(); gripped = false; boost = nil }
    /// Airlock (Build 100 review): the grip about to be let go is not a throw (a catch window's press dropped within
    /// KleptonCatchWindow.minAssistedHold): the next `apply` sees no release and hands the game the tracked velocity.
    mutating func forgetGrip() { gripped = false }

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

// MARK: - Catch assist

/// Airlock (Build 100): when a gravity-glove pull has just been made, so a catch is coming (docs/HANDS_GOAL.md
/// workstream 2). Alyx catches on a fresh press while the object is at the hand: the hand opens after the pull and closes
/// again in time. With PS VR2 controllers that press came a median 0.56 s after the pull (Build 92), with hands 0.67 s
/// (Build 97), because the grip waits for a tight fist (0.75) and then 60 ms; every hands close that started after about
/// 0.8 s missed, and so did 17 of 31 pulls. A pull is a short lock let go after a fast hand moving the way a glove flick
/// does: a fist (the grip) held at most `maxFistS` at `minPeak` or faster, or a pinch (the trigger held at least 0.15 s
/// without the grip, KleptonFlickProbe's lock) held at most `maxPinchS` at `minPinchPeak` or faster. The peak is the
/// fastest sample of the lock itself, at most `peakLookback` before it was let go (the Build 97 fist pulls' [throw]
/// peaks were 33-200 ms before the release, 12 of 34 at the 200 ms edge of that window, so 0.4 s). Its direction must be
/// toward the head or up (`pullShaped`): a punch, a shove or a forward toss is not a pull. A grip a catch window pressed
/// is never a lock: letting it go opens nothing (its release is reported in `assistedRelease`). Then KleptonHandGestures
/// opens a window in which the grip also presses on a looser close (KleptonCatchWindow). One per hand; the caller feeds
/// it only the hands the profile's `hands` serves (`KleptonHandsProfile.CatchAssist.serves`), only while the hand's pose
/// is tracked, and resets it whenever the controls were reset (KleptonHandGestureStream.takeControlsReset).
struct KleptonCatchAssist {
    /// What opened a window: the lock, how long it was held (s), the hand's fastest speed for it (m/s), and that peak's
    /// direction: its share toward the head (nil without a head pose) and upward, each from -1 to 1.
    struct Opening: Equatable {
        var source: KleptonCatchWindow.Source
        var lockHeld: Double
        var peak: Float
        var towardHead: Float? = nil
        var up: Float = 0
    }
    /// A short lock let go that opened no window, and why: `slow` (under the peak), `long` (a pinch held past
    /// `maxPinchS`), `direction` (not toward the head or up). Logged as a `[catch]` near miss so a session can show
    /// pulls the detector skipped. Fists held past `maxFistS` are holds, not near misses, and are not reported.
    struct Miss: Equatable {
        enum Why: String { case slow, long, direction }
        var opening: Opening
        var why: Why
        /// The `[catch]` line's text (after the tag). tools/session_scorecard.py parses it.
        func logLine(hand: Int) -> String {
            KleptonCatchWindow.lockText(hand: hand, source: opening.source, lockHeld: opening.lockHeld, peak: opening.peak,
                                        towardHead: opening.towardHead, up: opening.up) + ": no window (\(why.rawValue))"
        }
    }
    static let peakLookback = 0.4
    static let minPinchLock = 0.15
    /// A glove flick moves the hand back toward the head or up. `pullShaped`: the peak's share toward the head is at
    /// least `minTowardHead` (not clearly away from it), or its share upward is at least `minUp`. Without a head pose
    /// only the upward share is known, and the peak is taken as it comes. Not tuned on a session yet: every `[catch]`
    /// line logs both shares.
    static let minTowardHead: Float = -0.3
    static let minUp: Float = 0.5
    static func pullShaped(towardHead: Float?, up: Float) -> Bool {
        guard let towardHead else { return true }
        return towardHead >= minTowardHead || up >= minUp
    }

    let config: KleptonHandsProfile.CatchAssist
    private var samples: [(t: Double, v: SIMD3<Float>, p: SIMD3<Float>?)] = []
    private var gripped = false
    private var gripSince: Double?
    private var gripWasAssisted = false
    private var pinchSince: Double?
    private var lastTime: Double?
    /// This frame's near miss, if the frame let a short lock go without opening a window.
    private(set) var miss: Miss?
    /// On the frame a grip a catch window pressed is let go: how long it was held (s). The throw assist skips a release
    /// held under KleptonCatchWindow.minAssistedHold (a dip, not a throw).
    private(set) var assistedRelease: Double?

    init(_ config: KleptonHandsProfile.CatchAssist) { self.config = config }

    mutating func reset() {
        samples.removeAll(); gripped = false; gripSince = nil; gripWasAssisted = false; pinchSince = nil; lastTime = nil
        miss = nil; assistedRelease = nil
    }

    /// The lock's fastest sample since `since`, at most `peakLookback` back, as an opening (nil: no measured sample).
    private func peak(_ source: KleptonCatchWindow.Source, since: Double, at t: Double, head: SIMD3<Float>?) -> Opening {
        var best: (v: SIMD3<Float>, p: SIMD3<Float>?)?
        var fastest: Float = 0
        for s in samples where s.t >= since - 1e-9 && t - s.t <= Self.peakLookback {
            let speed = simd_length(s.v)
            if speed > fastest { fastest = speed; best = (s.v, s.p) }
        }
        var opening = Opening(source: source, lockHeld: t - since, peak: fastest)
        if let best, fastest > 0 {
            opening.up = best.v.y / fastest
            if let head, let p = best.p {
                let toHead = head - p, d = simd_length(toHead)
                if d.isFinite && d > 1e-3 { opening.towardHead = simd_dot(best.v, toHead) / (d * fastest) }
            }
        }
        return opening
    }

    /// One frame: the grip and trigger as published, whether the grip held now was pressed by a catch window
    /// (KleptonHandGestureStream.gripAssisted), the hand's velocity (`known` false when there is none) and position, and
    /// the head's position (same space; nil when not tracked), at the observation's time. Returns the opening on the
    /// frame a qualifying lock is let go.
    mutating func update(grip: Bool, trigger: Bool, assisted: Bool = false, linear: SIMD3<Float>, known: Bool,
                         position: SIMD3<Float>? = nil, head: SIMD3<Float>? = nil, at t: Double) -> Opening? {
        miss = nil; assistedRelease = nil
        guard t.isFinite else { reset(); return nil }
        if let lastTime, t < lastTime { reset() }
        lastTime = t
        if known && linear.x.isFinite && linear.y.isFinite && linear.z.isFinite {
            samples.append((t, linear, position.flatMap { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite ? $0 : nil }))
        }
        samples.removeAll { t - $0.t > Self.peakLookback }
        var opening: Opening?
        func judge(_ o: Opening, minPeak: Float, maxHeld: Double?) {
            if let maxHeld, o.lockHeld > maxHeld { miss = .init(opening: o, why: .long) }
            else if o.peak < minPeak { miss = .init(opening: o, why: .slow) }
            else if !Self.pullShaped(towardHead: o.towardHead, up: o.up) { miss = .init(opening: o, why: .direction) }
            else { opening = o }
        }
        if grip && !gripped { gripSince = t; gripWasAssisted = false }
        if grip && assisted { gripWasAssisted = true }
        if !grip && gripped, let since = gripSince {
            if gripWasAssisted { assistedRelease = t - since }
            else if t - since <= config.maxFistS {
                judge(peak(.fist, since: since, at: t, head: head), minPeak: config.minPeak, maxHeld: nil)
            }
            gripSince = nil; gripWasAssisted = false
        }
        gripped = grip
        if trigger && !grip {
            if pinchSince == nil { pinchSince = t }
        } else if let since = pinchSince {
            pinchSince = nil
            // Let go, not closed into a fist: a grip held when the window would open means no window.
            if !trigger && !grip && t - since >= Self.minPinchLock {
                judge(peak(.pinch, since: since, at: t, head: head), minPeak: config.minPinchPeak, maxHeld: config.maxPinchS)
            }
        }
        return opening
    }
}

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

// MARK: - Hands profile

/// Airlock (Build 99): one game's hand settings as data, schema 1. `packages/<id>/hands.json` is the source, layered on
/// its `base` (`_default`, then `_default-shooter`, then the game). tools/gen_hands_profiles.py compiles every package
/// into the launcher (HandsProfiles.generated.swift), and AirlockInput.applyToGame sets `current` at Play, before the
/// game boots and before anything that reads it exists. Everything the hand code used to hard-code reads from here;
/// the types' defaults are `.alyx`, which is Build 98's literals exactly plus (Build 100) the catch assist's numbers,
/// which act only in a window that only KleptonControllers opens, so every host test that builds them with their default
/// initializers behaves as it did. `current` starts as `.alyx` in the launcher build (a run that skips the launcher plays
/// Build 98's Alyx with the catch assist) and as `.generic` without it: Build 98's non-launcher build ran no gun curl and
/// no Alyx helper, and `.generic` is those same hands without them (and without the catch assist), so that build behaves
/// as it did too. Kept in this file because a new Sources file would change the kit-pinned Swift list (gen_xcodeproj.py).
struct KleptonHandsProfile: Codable, Equatable, Sendable {
    static let schemaVersion = 1

    /// The Touch control a gesture drives. Primary is A (right) / X (left), secondary B / Y; Menu exists only on the
    /// left Touch controller. `selector` is the stick click on the weapon hand only, held through a hidden finger for
    /// `inventoryGraceMs`: Alyx's weapon selector (KleptonHandGestures.inventoryPinch).
    enum Control: String, Codable, Sendable, CaseIterable {
        case none, trigger, grip, primary, secondary, menu, stickClick, selector, stick
    }
    /// One hand's row of the gesture table. Pinches are thumb to fingertip; `fingersCurl` is the middle, ring and
    /// little fingers curled (the grip); `thumbOnIndex` is the virtual stick (the thumb sliding on the curled index).
    struct GestureMap: Codable, Equatable, Sendable {
        var indexPinch: Control, middlePinch: Control, ringPinch: Control, littlePinch: Control
        var thumbToPalm: Control, fingersCurl: Control, thumbOnIndex: Control
        /// Index 0, middle 1, ring 2, little 3. A switch, not an array: the mapper asks every frame.
        func pinch(_ finger: Int) -> Control {
            switch finger {
            case 0: return indexPinch
            case 1: return middlePinch
            case 2: return ringPinch
            default: return littlePinch
            }
        }
        /// The finger whose pinch is the trigger (first match), if any.
        var triggerFinger: Int? {
            indexPinch == .trigger ? 0 : middlePinch == .trigger ? 1 : ringPinch == .trigger ? 2
                : littlePinch == .trigger ? 3 : nil
        }
    }
    struct Gestures: Codable, Equatable, Sendable { var left: GestureMap, right: GestureMap }

    /// Where an index trigger comes from. `pinch` is the table's trigger pinch; `gunCurl` is the gun posture's index
    /// curl (KleptonPewPew), delivered as Alyx's optical fire with that helper and as the trigger itself without it.
    enum TriggerSource: String, Codable, Sendable { case pinch, gunCurl }
    /// By role rather than by side, because the weapon hand follows the game (`weaponHand`).
    struct Triggers: Codable, Equatable, Sendable {
        var weapon: [TriggerSource], offhand: [TriggerSource]
        func sources(weapon isWeapon: Bool) -> [TriggerSource] { isWeapon ? weapon : offhand }
        var gunCurl: Bool { weapon.contains(.gunCurl) || offhand.contains(.gunCurl) }
    }

    enum WeaponHand: String, Codable, Sendable {
        case game, left, right
        /// 0 left, 1 right. `game` is the game's own choice (OpenVR SetDominantHand), which only the launcher build's
        /// shim can answer: the caller passes it, and without one it is the right hand.
        func index(game: Int? = nil) -> Int {
            switch self {
            case .left: return 0
            case .right: return 1
            case .game: return game.map { $0 == 0 ? 0 : 1 } ?? 1
            }
        }
    }

    /// Distances in millimetres and times in milliseconds, as people tune them; `tuning` has them in metres and seconds.
    struct Thresholds: Codable, Equatable, Sendable {
        /// Thumb to fingertip: pressed at `pinchClosedMm` or nearer, released by `pinchOpenMm`.
        var pinchClosedMm: Float, pinchOpenMm: Float
        /// Fingertip to the middle of its metacarpal, for the grip and the stick's curled index.
        var curlClosedMm: Float, curlOpenMm: Float
        /// How long a pinch or the grip must hold before it presses, and how long a held grip survives a hidden finger.
        var dwellMs: Double, gripGraceMs: Double
        /// The virtual stick: arming time, thumb travel for full deflection, and the deadzone (a fraction of it).
        var stickArmMs: Double, stickRangeMm: Float, deadzone: Float
        /// How long a held selector pinch survives a hidden little finger.
        var inventoryGraceMs: Double
        var tuning: Tuning {
            .init(pinchClosed: pinchClosedMm / 1000, pinchOpen: pinchOpenMm / 1000, curlClosed: curlClosedMm / 1000,
                  curlOpen: curlOpenMm / 1000, dwell: dwellMs / 1000, gripGrace: gripGraceMs / 1000,
                  stickArm: stickArmMs / 1000, stickRange: stickRangeMm / 1000, deadzone: deadzone,
                  stickSpan: 1 - deadzone, inventoryGrace: inventoryGraceMs / 1000)
        }
    }
    /// The thresholds as the mapper uses them. For `.alyx` each equals the literal it replaced, bit for bit (25/1000 is
    /// the Float nearest 0.025, as the literal is; tests/hand_profile.swift checks every one).
    struct Tuning: Equatable, Sendable {
        var pinchClosed: Float, pinchOpen: Float, curlClosed: Float, curlOpen: Float
        var dwell: Double, gripGrace: Double, stickArm: Double, stickRange: Float, deadzone: Float, stickSpan: Float
        var inventoryGrace: Double
    }

    /// KleptonThrowAssist's four numbers; null in a profile turns the assist off (climbing, rhythm games).
    struct ThrowRelease: Codable, Equatable, Sendable { var windowS: Double, holdS: Double, minPeak: Float, minGain: Float }
    /// Airlock (Build 100): the catch assist's numbers (KleptonCatchAssist, KleptonCatchWindow); null turns it off.
    struct CatchAssist: Codable, Equatable, Sendable {
        /// `offhand`: never the weapon hand. `both`: the weapon hand too, but never while gun curl runs on it (its
        /// curled fingers are the fire gesture). Whether the weapon hand is empty is not something the hand code can
        /// see: the runtime reports which actions are routed, never what a hand holds (klvr_point_teleport.h).
        enum Hands: String, Codable, Sendable { case offhand, both }
        /// How long after the lock is let go the looser press stays available (s).
        var windowS: Double
        /// The grip value (the middle, ring and little fingers' mean curl) that presses inside a window, and the two
        /// visible fingers' mean that does when the third is hidden. The stock press is 0.75 with all three.
        var closeCurl: Float, twoFingerCurl: Float
        /// How long that close must hold before it presses (ms); the stock grip waits `thresholds.dwellMs`.
        var dwellMs: Double
        /// A fist lock: the hand's fastest speed in it (at most 0.4 s before it opened, m/s), and the longest fist that
        /// counts.
        var minPeak: Float, maxFistS: Double
        /// A pinch lock (the trigger held 0.15 s or more without the grip): the same fastest speed (m/s), and the longest
        /// pinch that counts (a pinch held to aim and let go is not a pull).
        var minPinchPeak: Float, maxPinchS: Double
        var hands: Hands

        /// Whether the assist serves this hand: `weaponHand` as KleptonControllers resolves it, `gunCurl` whether gun
        /// curl runs on this hand.
        func serves(hand: Int, weaponHand: Int, gunCurl: Bool) -> Bool {
            switch hands {
            case .offhand: return hand != weaponHand
            case .both: return hand != weaponHand || !gunCurl
            }
        }
    }
    struct Assists: Codable, Equatable, Sendable {
        var `throw`: ThrowRelease?
        /// KleptonAimPull's hold on the published pose through a gun-curl pull.
        var aimHold: Bool
        /// KleptonHandPoseFilter's smoothing and pinch latch on the published pose.
        var poseFilter: Bool
        /// Airlock (Build 100): a looser grip press just after a gravity-glove pull (KleptonCatchAssist); nil is off, and
        /// leaves the profile's JSON, and so its hash, as it was without the key.
        var `catch`: CatchAssist? = nil
    }

    struct PerHand: Codable, Equatable, Sendable { var left: [Float]?, right: [Float]? }
    /// KL_HAND_ROT_L/_R (degrees) and KL_HAND_POS_L/_R (metres) in the grip's own frame; null leaves them alone.
    struct Pose: Codable, Equatable, Sendable { var gripRotDeg: PerHand?, gripPosM: PerHand? }

    /// What each API door is told. Null leaves the runtime's own default (and whatever the bundled env file says).
    struct OpenVRDoor: Codable, Equatable, Sendable {
        /// KLVR_CONTROLLER_TYPE and KLVR_BINDING_FILE.
        var controllerType: String?, bindingFile: String?
        /// Skeletal input: data only until the shim reads a knob for it (M8).
        var skeleton: String
        /// KLVR_REPORT_GAME_HZ.
        var reportGameHz: Bool?
    }
    struct OpenXRDoor: Codable, Equatable, Sendable {
        /// XR_EXT_hand_tracking: data only until kl_openxr has it (M8).
        var hands: String
        /// KL_XR_GRIP_PITCH and KL_XR_AIM_PITCH.
        var gripPitchDeg: Float?, aimPitchDeg: Float?
    }
    struct Doors: Codable, Equatable, Sendable { var openvr: OpenVRDoor, openxr: OpenXRDoor }

    struct Match: Codable, Equatable, Sendable { var steamApp: [Int] }

    /// The Alyx-only code a profile opts into by name: Swift blocks under KL_ALYX_LAUNCHER, so a build without the
    /// launcher has none of them whatever the profile says.
    enum Helper: String, CaseIterable, Sendable {
        case opticalFire = "alyx.opticalFire", pointTeleport = "alyx.pointTeleport"
        case slidePriority = "alyx.slidePriority", pistolSupport = "alyx.pistolSupport", observers = "alyx.observers"
    }

    var schema: Int
    var id: String
    /// Bumped by hand with each change, so a session log names the revision it played.
    var rev: Int
    var base: String?
    var match: Match
    var weaponHand: WeaponHand
    var gestures: Gestures
    var triggers: Triggers
    var thresholds: Thresholds
    var assists: Assists
    var helpers: [String]
    var pose: Pose
    var doors: Doors

    func has(_ helper: Helper) -> Bool { helpers.contains(helper.rawValue) }
    /// The hands' throw assist, or nil when the profile turns it off.
    var throwAssist: KleptonThrowAssist? {
        assists.throw.map { KleptonThrowAssist(window: $0.windowS, hold: $0.holdS, minPeak: $0.minPeak, minGain: $0.minGain) }
    }

    /// Read by the controllers when they are made (after Play) and frozen there for the session.
    /// Airlock (Build 99): without the launcher nothing sets it, and `.alyx` there would be Alyx's gun curl on both hands
    /// without its optical-fire helper, delivered as the trigger: a mix that never shipped. `.generic` is Build 98's
    /// non-launcher hands exactly (the same table, thresholds and assists; no gun curl, no helper).
    #if KL_ALYX_LAUNCHER
    nonisolated(unsafe) static var current: KleptonHandsProfile = .alyx
    #else
    nonisolated(unsafe) static var current: KleptonHandsProfile = .generic
    #endif
    /// Where `current` came from, for the `[hands] profile` line: default, packaged, toggle or override.
    nonisolated(unsafe) static var currentSource = "default"
    /// Why a developer override was not used, if it was not (logged after the profile line).
    nonisolated(unsafe) static var currentNote: String?

    /// Build 98's gesture table, which every profile so far keeps.
    static let build98Gestures = Gestures(
        left: .init(indexPinch: .trigger, middlePinch: .secondary, ringPinch: .primary, littlePinch: .menu,
                    thumbToPalm: .stickClick, fingersCurl: .grip, thumbOnIndex: .stick),
        right: .init(indexPinch: .trigger, middlePinch: .secondary, ringPinch: .primary, littlePinch: .selector,
                     thumbToPalm: .stickClick, fingersCurl: .grip, thumbOnIndex: .stick))
    static let build98Thresholds = Thresholds(pinchClosedMm: 25, pinchOpenMm: 50, curlClosedMm: 25, curlOpenMm: 70,
                                              dwellMs: 60, gripGraceMs: 80, stickArmMs: 100, stickRangeMm: 25,
                                              deadzone: 0.2, inventoryGraceMs: 150)
    static let build98Assists = Assists(throw: .init(windowS: 0.2, holdS: 0.1, minPeak: 1.2, minGain: 1.25),
                                        aimHold: true, poseFilter: true)
    /// Airlock (Build 100): the catch assist from the Build 92 controller and Build 97 hands sessions (KleptonCatchAssist):
    /// a 0.8 s window (the latest catch the game took was 0.79 s after the pull's release, and every close that started
    /// later missed), pressing at a 0.55 grip value (0.65 for two visible fingers) after 15 ms (two observations at
    /// 90 Hz), for fists of at most 0.7 s and pinches of at most 1 s at 1.4 m/s or faster, on the off hand (all 31
    /// hands pulls were the left hand's; the weapon hand's curls are the fire gesture). Pinches were 1.0 m/s and any
    /// length until the Build 100 review: in the Build 97 session 18 of the 25 pinches let go that met that rule had no
    /// pull near them.
    static let build100Catch = CatchAssist(windowS: 0.8, closeCurl: 0.55, twoFingerCurl: 0.65, dwellMs: 15, minPeak: 1.4,
                                           maxFistS: 0.7, minPinchPeak: 1.4, maxPinchS: 1.0, hands: .offhand)
    static let unsetDoors = Doors(openvr: .init(controllerType: nil, bindingFile: nil, skeleton: "full", reportGameHz: nil),
                                  openxr: .init(hands: "off", gripPitchDeg: nil, aimPitchDeg: nil))

    /// Half-Life: Alyx: Build 98's hands (gun curl on both hands, because Pew ran on both and set the optical-fire mode
    /// on both; every Alyx helper) plus, from rev 2 (Build 100), the catch assist. Without it (`assists.catch` nil, rev 1)
    /// this is Build 99's profile exactly, hash included. packages/alyx/hands.json compiles to exactly this
    /// (tests/hand_profile.swift).
    static let alyx = KleptonHandsProfile(
        schema: 1, id: "alyx", rev: 2, base: "_default-shooter", match: .init(steamApp: [546560]), weaponHand: .game,
        gestures: build98Gestures, triggers: .init(weapon: [.pinch, .gunCurl], offhand: [.pinch, .gunCurl]),
        thresholds: build98Thresholds,
        assists: .init(throw: build98Assists.throw, aimHold: true, poseFilter: true, catch: build100Catch),
        helpers: Helper.allCases.map(\.rawValue), pose: .init(gripRotDeg: nil, gripPosM: nil), doors: unsetDoors)
    /// Any game: the same tuned hands as plain Touch emulation, no gun curl and no helpers (packages/_default).
    static let generic = KleptonHandsProfile(
        schema: 1, id: "_default", rev: 1, base: nil, match: .init(steamApp: []), weaponHand: .game,
        gestures: build98Gestures, triggers: .init(weapon: [.pinch], offhand: [.pinch]),
        thresholds: build98Thresholds, assists: build98Assists, helpers: [],
        pose: .init(gripRotDeg: nil, gripPosM: nil), doors: unsetDoors)
    /// `generic` plus gun curl on the weapon hand, delivered as the trigger (packages/_default-shooter).
    static let genericShooter: KleptonHandsProfile = {
        var p = generic
        p.id = "_default-shooter"; p.base = "_default"; p.triggers.weapon = [.pinch, .gunCurl]
        return p
    }()

    /// The profile a Steam app plays: the one in `profiles` whose match.steamApp names it (first in id order; the
    /// generator lets only one claim an app), else `_default-shooter` (or `.genericShooter` when even that is missing).
    /// AirlockInput.applyHandsProfile's choice before its toggle and override, here so a host test can make it.
    static func forSteamApp(_ app: Int, in profiles: [String: KleptonHandsProfile]) -> KleptonHandsProfile {
        profiles.keys.sorted().compactMap { profiles[$0] }.first { $0.match.steamApp.contains(app) }
            ?? profiles["_default-shooter"] ?? .genericShooter
    }

    /// The first 12 hex digits of SHA-256 over the canonical JSON (keys sorted): the scorecard refuses to compare
    /// sessions whose profiles differ by this.
    var sha: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(self) else { return "unencodable" }
        return SHA256.hash(data: data).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    /// The `[hands] profile` line's text (after the tag). `built` are the helpers this build has; the profile's others
    /// are listed as unavailable rather than claimed. tools/session_scorecard.py parses it.
    /// Airlock (Build 99): `gunCurl` and `teleport` are the session's switches past the profile (the player's Fire and
    /// point-teleport settings, as the controllers resolved them), when the caller knows them: the profile's hash alone
    /// does not say what ran, and the scorecard's --baseline compares them too. Airlock (Build 100): `catchAssist`
    /// whether the catch assist ran (the profile has it, and the `airlock.catchAssist` switch did not take it out).
    func logLine(source: String, built: Set<Helper>, gunCurl: Bool? = nil, teleport: Bool? = nil,
                 catchAssist: Bool? = nil) -> String {
        let on = helpers.filter { name in built.contains { $0.rawValue == name } }
        let off = helpers.filter { name in !built.contains { $0.rawValue == name } }
        func list(_ s: [TriggerSource]) -> String { s.isEmpty ? "none" : s.map(\.rawValue).joined(separator: "+") }
        func onOff(_ key: String, _ v: Bool?) -> String { v.map { " \(key)=\($0 ? "on" : "off")" } ?? "" }
        return "profile id=\(id) rev=\(rev) sha=\(sha) helpers=\(on.isEmpty ? "none" : on.joined(separator: ","))"
            + " weapon=\(weaponHand.rawValue) triggers=weapon:\(list(triggers.weapon)),offhand:\(list(triggers.offhand))"
            + " source=\(source)" + (off.isEmpty ? "" : " unavailable=\(off.joined(separator: ","))")
            + onOff("gunCurl", gunCurl) + onOff("teleport", teleport) + onOff("catch", catchAssist)
    }

    /// Airlock (Build 100): the hidden A/B switch's defaults key (AirlockInput.applyHandsProfile reads it at Play).
    static let catchAssistKey = "airlock.catchAssist"
    /// Whether a stored `airlock.catchAssist` turns the catch assist off: false, 0, or a string that says so ("NO",
    /// "false", "0", "off", as `defaults write` or a launch argument leaves it). Absent, true or anything else: on.
    static func catchSwitchedOff(_ setting: Any?) -> Bool {
        switch setting {
        case let s as String: return ["0", "false", "no", "off"].contains(s.lowercased())
        case let b as Bool: return !b
        case let n as NSNumber: return n.intValue == 0
        default: return false
        }
    }
    /// This profile as a session with that setting plays it: without `assists.catch` when the switch is off (its hash
    /// changes with it, and the scorecard's --baseline sees the difference), unchanged otherwise.
    func applyingCatchSwitch(_ setting: Any?) -> KleptonHandsProfile {
        guard Self.catchSwitchedOff(setting), assists.catch != nil else { return self }
        var p = self
        p.assists.catch = nil
        return p
    }

    enum LoadError: Error, CustomStringConvertible {
        case notAnObject, unknownBase(String), schema(Int), unknownKey(String), invalid(String)
        var description: String {
            switch self {
            case .notAnObject: return "not a JSON object"
            case .unknownBase(let id): return "unknown base \"\(id)\""
            case .schema(let n): return "schema \(n), this build reads \(KleptonHandsProfile.schemaVersion)"
            case .unknownKey(let path): return "unknown key \(path) (schema \(KleptonHandsProfile.schemaVersion))"
            case .invalid(let why): return why
            }
        }
    }

    /// Every key schema 1 has, nested as the JSON nests them: a profile with every optional set, encoded (the encoder
    /// leaves out a nil). A function, not a stored `let`, because `[String: Any]` is not Sendable.
    static func schemaKeys() -> [String: Any] {
        var p = alyx
        p.base = ""; p.assists.throw = build98Assists.throw; p.assists.catch = build100Catch
        p.pose = .init(gripRotDeg: .init(left: [], right: []), gripPosM: .init(left: [], right: []))
        p.doors.openvr.controllerType = ""; p.doors.openvr.bindingFile = ""; p.doors.openvr.reportGameHz = false
        p.doors.openxr.gripPitchDeg = 0; p.doors.openxr.aimPitchDeg = 0
        return (try? p.jsonObject()) ?? [:]
    }

    /// The keys of `object` that schema 1 does not have, as dotted paths. JSONDecoder skips them silently, so without
    /// this a misspelled key (`pinchCloseMm`) would leave an override doing nothing while the log says it was used.
    /// `evidence` is free text at the top, as in the packages (tools/gen_hands_profiles.py FREE_TEXT).
    static func unknownKeys(_ object: [String: Any], schema: [String: Any], path: String = "") -> [String] {
        object.keys.sorted().flatMap { key -> [String] in
            let at = path.isEmpty ? key : "\(path).\(key)"
            guard let known = schema[key] else { return path.isEmpty && key == "evidence" ? [] : [at] }
            if let sub = object[key] as? [String: Any], let subSchema = known as? [String: Any] {
                return unknownKeys(sub, schema: subSchema, path: at)
            }
            return []
        }
    }

    /// tools/gen_hands_profiles.py's checks past the types (its check() and validate()), for the one kind of file the
    /// generator never sees: a developer override in Documents/hand-profiles. Each limit is one the mapper needs:
    /// swapped pinch or curl distances invert `proximity`, a zero stick range divides by zero, a two-value grip rotation
    /// reaches the runtime as a malformed KL_HAND_ROT. Throws the first problem found.
    func validate() throws {
        func fail(_ why: String) -> LoadError { .invalid("profile \(id): \(why)") }
        let t = thresholds
        guard t.pinchClosedMm > 0, t.pinchClosedMm < t.pinchOpenMm else {
            throw fail("pinchClosedMm must be positive and below pinchOpenMm")
        }
        guard t.curlClosedMm > 0, t.curlClosedMm < t.curlOpenMm else {
            throw fail("curlClosedMm must be positive and below curlOpenMm")
        }
        guard t.deadzone >= 0, t.deadzone < 1 else { throw fail("deadzone is a fraction of the stick's range, 0 to below 1") }
        for (key, v) in [("dwellMs", t.dwellMs), ("gripGraceMs", t.gripGraceMs), ("stickArmMs", t.stickArmMs),
                         ("inventoryGraceMs", t.inventoryGraceMs)] where !(v >= 0) {
            throw fail("\(key) must be positive")
        }
        guard t.stickRangeMm > 0 else { throw fail("stickRangeMm must be positive") }
        // Airlock (Build 100): a catch press at or under the release threshold would press on the open hand that arms it.
        if let c = assists.catch {
            guard c.windowS > 0, c.windowS <= 2 else { throw fail("assists.catch.windowS must be above 0 and at most 2 s") }
            for (key, v) in [("closeCurl", c.closeCurl), ("twoFingerCurl", c.twoFingerCurl)]
            where !(v > GestureLatch.releaseThreshold && v <= 1) {
                throw fail("assists.catch.\(key) must be above the grip's release (0.35) and at most 1")
            }
            for (key, v) in [("dwellMs", c.dwellMs), ("minPeak", Double(c.minPeak)), ("minPinchPeak", Double(c.minPinchPeak))]
            where !(v >= 0) {
                throw fail("assists.catch.\(key) must be positive")
            }
            for (key, v) in [("maxFistS", c.maxFistS), ("maxPinchS", c.maxPinchS)] where !(v > 0) {
                throw fail("assists.catch.\(key) must be positive")
            }
        }
        for (role, sources) in [("weapon", triggers.weapon), ("offhand", triggers.offhand)]
        where Set(sources).count != sources.count {
            throw fail("triggers.\(role) names a source twice")
        }
        guard Set(helpers).count == helpers.count else { throw fail("a helper is named twice") }
        for name in helpers where Helper(rawValue: name) == nil {
            throw fail("helper \"\(name)\" is not one of \(Helper.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        for (name, perHand) in [("gripRotDeg", pose.gripRotDeg), ("gripPosM", pose.gripPosM)] {
            for (side, v) in [("left", perHand?.left), ("right", perHand?.right)] where v != nil && v!.count != 3 {
                throw fail("pose.\(name).\(side) is x,y,z")
            }
        }
        let xrHands = ["off", "joints", "joints+profile"]
        guard xrHands.contains(doors.openxr.hands) else {
            throw fail("doors.openxr.hands \"\(doors.openxr.hands)\" is not one of \(xrHands.joined(separator: ", "))")
        }
        // Each gesture drives only the controls the mapper gives it a channel for (the generator's GESTURE_MAP).
        let pinch: [Control] = [.none, .trigger, .primary, .secondary, .menu, .stickClick, .selector]
        for (side, m) in [("left", gestures.left), ("right", gestures.right)] {
            let allowed: [(String, Control, [Control])] = [
                ("indexPinch", m.indexPinch, pinch), ("middlePinch", m.middlePinch, pinch),
                ("ringPinch", m.ringPinch, pinch), ("littlePinch", m.littlePinch, pinch),
                ("thumbToPalm", m.thumbToPalm, [.none, .primary, .secondary, .menu, .stickClick]),
                ("fingersCurl", m.fingersCurl, [.none, .grip]), ("thumbOnIndex", m.thumbOnIndex, [.none, .stick])]
            for (name, control, ok) in allowed where !ok.contains(control) {
                throw fail("gestures.\(side).\(name): \(control.rawValue) is not one of "
                           + ok.map(\.rawValue).joined(separator: ", "))
            }
        }
    }

    /// `top` over `base`: objects merge key by key, anything else (arrays and null included) replaces. The same rule
    /// as tools/gen_hands_profiles.py.
    static func layered(_ top: [String: Any], over base: [String: Any]) -> [String: Any] {
        var out = base
        for (key, value) in top {
            if let object = value as? [String: Any], let under = out[key] as? [String: Any] {
                out[key] = layered(object, over: under)
            } else { out[key] = value }
        }
        return out
    }

    func jsonObject() throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(self)) as? [String: Any]
        else { throw LoadError.notAnObject }
        return object
    }

    /// A profile file layered on the profile its `base` names (looked up in `known`) or, when it names none, on
    /// `fallback`: a developer override can then hold only the keys it changes.
    /// Airlock (Build 99): checked as the generator checks the packages (`unknownKeys`, `validate`), so a bad override
    /// throws and the caller keeps the chosen profile instead of playing a file that does nothing or worse.
    static func decode(_ data: Data, known: [String: KleptonHandsProfile],
                       fallback: KleptonHandsProfile? = nil) throws -> KleptonHandsProfile {
        guard let top = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw LoadError.notAnObject }
        if let key = unknownKeys(top, schema: schemaKeys()).first { throw LoadError.unknownKey(key) }
        var merged = top
        if let id = top["base"] as? String {
            guard let base = known[id] else { throw LoadError.unknownBase(id) }
            merged = layered(top, over: try base.jsonObject())
        } else if let fallback {
            merged = layered(top, over: try fallback.jsonObject())
        }
        let profile = try JSONDecoder().decode(Self.self, from: JSONSerialization.data(withJSONObject: merged))
        guard profile.schema == schemaVersion else { throw LoadError.schema(profile.schema) }
        try profile.validate()
        return profile
    }
}

/// Airlock (Build 99): presses and holds per Touch component and hand, for the periodic `[hands] summary` line. Unlike
/// the shim's `[input]` transitions, which stop after 400, it never stops: at most one line per hand every `interval`,
/// for a window in which something happened. A press shorter than `shortPress`, and one that starts within `nearLoss`
/// of the hand coming back from a tracking loss, are counted apart: deliberate presses last longer and start on a
/// tracked hand, so those are the false-press proxies the scorecard reports.
struct KleptonHandsSummary {
    static let interval = 30.0, shortPress = 0.06, nearLoss = 0.15
    /// The line's components: trigger, grip, A/X, B/Y, menu (Start or Back), stick click, stick (touched, clicked or
    /// not; on hands, the thumb on the curled index) and curl (a gun curl handed to the game, as optical fire or as the
    /// trigger).
    static let names = ["trigger", "grip", "a", "b", "menu", "stickclick", "stick", "curl"]
    private struct Tally { var presses = 0, short = 0, nearLoss = 0, held = 0.0, down: Double?, counted: Double? }
    private var tallies = [[Tally]](repeating: [Tally](repeating: Tally(), count: 8), count: 2)
    private var frames = [0, 0], lostFrames = [0, 0]
    private var tracked: [Bool?] = [nil, nil], regainedAt: [Double?] = [nil, nil]
    private var windowStart: Double?
    /// `hands` or `controllers`: which path published the words.
    var input: String

    init(input: String) { self.input = input }

    /// The components a published Touch word holds down, as a bit mask in `names` order (OVRPRawButton's layout).
    /// The stick touch is tallied apart from the click: a controller's click always happens on a touching thumb, and
    /// letting the click end the touch made one resting thumb several touches, some under 60 ms, which inflated the
    /// controller baseline. The hands pass only the touch that is not a press (KleptonControllers), so there the stick
    /// is still the thumb on the curled index, as before.
    static func pressed(buttons: UInt32, touches: UInt32, hand: Int, curl: Bool) -> UInt8 {
        let left = hand == 0
        var mask: UInt8 = 0
        if buttons & (left ? 0x1000_0000 : 0x0400_0000) != 0 { mask |= 1 << 0 }
        if buttons & (left ? 0x2000_0000 : 0x0800_0000) != 0 { mask |= 1 << 1 }
        if buttons & (left ? 0x100 : 0x1) != 0 { mask |= 1 << 2 }
        if buttons & (left ? 0x200 : 0x2) != 0 { mask |= 1 << 3 }
        if buttons & 0x30_0000 != 0 { mask |= 1 << 4 }
        let stick: UInt32 = left ? 0x400 : 0x4
        if buttons & stick != 0 { mask |= 1 << 5 }
        if touches & stick != 0 { mask |= 1 << 6 }
        if curl { mask |= 1 << 7 }
        return mask
    }

    /// One published frame of one hand.
    mutating func observe(hand: Int, pressed mask: UInt8, tracked isTracked: Bool, at t: Double) {
        guard (0...1).contains(hand), t.isFinite else { return }
        if windowStart == nil { windowStart = t }
        frames[hand] += 1
        if !isTracked { lostFrames[hand] += 1 } else if tracked[hand] == false { regainedAt[hand] = t }
        tracked[hand] = isTracked
        for c in 0..<8 {
            let down = mask & (1 << c) != 0
            if down && tallies[hand][c].down == nil {
                tallies[hand][c].down = t; tallies[hand][c].counted = t; tallies[hand][c].presses += 1
                if let back = regainedAt[hand], t - back <= Self.nearLoss { tallies[hand][c].nearLoss += 1 }
            } else if !down, let start = tallies[hand][c].down {
                tallies[hand][c].held += t - (tallies[hand][c].counted ?? start)
                if t - start < Self.shortPress { tallies[hand][c].short += 1 }
                tallies[hand][c].down = nil; tallies[hand][c].counted = nil
            }
        }
    }

    /// The window's lines once `interval` has passed (or at the end of a session, `force`), one per hand that did
    /// anything; nil otherwise. Each component reads presses,held seconds,short presses,presses near a tracking loss.
    mutating func lines(at t: Double, force: Bool = false) -> [String]? {
        guard let start = windowStart, t.isFinite, force || t - start >= Self.interval else { return nil }
        var out: [String] = []
        for hand in 0...1 {
            for c in 0..<8 {
                if let from = tallies[hand][c].counted { tallies[hand][c].held += max(0, t - from); tallies[hand][c].counted = t }
            }
            let row = tallies[hand]
            if row.contains(where: { $0.presses > 0 || $0.held > 0 }) || lostFrames[hand] > 0 {
                let parts = (0..<8).map { c in
                    String(format: "%@=%d,%.3f,%d,%d", Self.names[c], row[c].presses, row[c].held, row[c].short, row[c].nearLoss)
                }
                out.append(String(format: "hand=%@ input=%@ span_s=%.1f frames=%d lost_frames=%d ",
                                  hand == 0 ? "L" : "R", input, t - start, frames[hand], lostFrames[hand])
                           + parts.joined(separator: " "))
            }
            for c in 0..<8 {
                tallies[hand][c].presses = 0; tallies[hand][c].short = 0; tallies[hand][c].nearLoss = 0
                tallies[hand][c].held = 0
            }
            frames[hand] = 0; lostFrames[hand] = 0
        }
        windowStart = t
        return out.isEmpty ? nil : out
    }
}

/// Airlock (Build 99): the trigger path's stand-in for the native edge latch. Through the alyx.opticalFire helper a
/// gun-curl press raises the optical bits, which kl_ovrp counts as a press (optical_fire_press_sequence) and the shim
/// hands to the game's next input update even when the level is already gone (KlvrOpticalFireDelivery, up to 100 ms):
/// that is why KleptonFireDeliveryPolicy may drop an admitted pull at once on a posture rejection or a competing
/// control. The trigger has no such latch (kl_ovrp_set_controller_input overwrites the level), so a pull dropped one
/// hand frame after it was admitted would be 11 ms of trigger that the game's poll can miss. This keeps an admitted
/// gun-curl trigger up for `minimum` from its rise (two or three game polls at 90 Hz) unless a hard cancellation ends
/// it (input blocked, travel owning the hand, a new input revision or weapon hand: the ones that close the optical path
/// too). A press already longer than that releases when the policy does. One per hand. With the helper
/// (`opticalFireMode`) it changes nothing: the native latch holds that press.
struct KleptonGunCurlTrigger {
    static let minimum = 0.03
    private var rose: Double?

    mutating func reset() { rose = nil }

    /// The controls to publish: `input` after both delivery checks, through KleptonGestureOutput.publishingGunCurl.
    mutating func publish(_ input: KleptonGestureOutput, at t: Double, cancel: Bool) -> KleptonGestureOutput {
        guard !input.opticalFireMode, !cancel, t.isFinite else { rose = nil; return input.publishingGunCurl() }
        if input.opticalFire {
            if rose == nil { rose = t }
            return input.publishingGunCurl()
        }
        guard let start = rose, t >= start, t - start < Self.minimum else { rose = nil; return input }
        var out = input
        out.trigger = 1
        return out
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
