import SwiftUI
import UIKit
import GameController
import ARKit
import SteamLauncherKit

/// How the player wants to play. Auto plays with the PS VR2 Sense controllers when both are on and
/// with bare hands otherwise. The choice is resolved once, at Play: the game reads it as it boots
/// (`AirlockInput.applyToGame`) and keeps it until it exits.
enum InputChoice: String, CaseIterable, Identifiable {
    case auto, controllers, hands
    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .controllers: return "Controllers"
        case .hands: return "Hands"
        }
    }

    var symbol: String {
        switch self {
        case .auto: return "sparkles"
        case .controllers: return "gamecontroller.fill"
        case .hands: return "hand.raised.fill"
        }
    }

    var blurb: String {
        switch self {
        case .auto: return "Controllers when both are on, hands otherwise."
        case .controllers: return "PS VR2 Sense controllers, always."
        case .hands: return "Bare hands, even with controllers on."
        }
    }
}

/// What a session actually plays with.
enum InputMode: String {
    case controllers, hands

    var title: String { self == .hands ? "Hands" : "Controllers" }
    var symbol: String { self == .hands ? "hand.raised.fill" : "gamecontroller.fill" }
}

/// The session's input, shared with the game side, whose boot thread reads it.
enum AirlockInput {
    /// Whether this build carries the hand-tracking system (built with KL_HANDS_ONLY). Without it the
    /// Sense controllers are the only input.
    #if KL_HANDS_ONLY
    static let handsAvailable = true
    #else
    static let handsAvailable = false
    #endif

    static let preferenceKey = "airlock.inputChoice"

    /// Written on the main thread at Play, before the game's boot thread starts; read there after.
    nonisolated(unsafe) static var session: InputMode = handsAvailable ? .hands : .controllers
    /// False until the launcher commits a session. A run that skips the launcher (a test script that
    /// pushed Documents/alyx-env.txt) keeps whatever its env file says.
    nonisolated(unsafe) static var committed = false
    /// Airlock (Build 99): the Steam app the session plays, settled with the input at Play. The hands profile is
    /// chosen by it.
    nonisolated(unsafe) static var gameAppID = GameProfile.halfLifeAlyx.appID

    static func commit(_ mode: InputMode, appID: UInt32? = nil) {
        session = mode
        if let appID { gameAppID = appID }
        committed = true
    }

    /// Called by the boot thread right after kl_app_configure has applied the bundled alyx-env.txt
    /// (which bakes in the hands build's values) and before kl_app_boot. The OpenVR shim, the Lua
    /// bridge, the pose observer and the compositor's hand tracking all read these at or after boot,
    /// so the whole game starts in the session's mode. Controllers get Klepton's original Sense
    /// path: no hand tracking, no hand gestures, no aim bridge.
    static func applyToGame() {
        guard committed else { return }
        if handsAvailable {
            let value = session == .hands ? "1" : "0"
            // Airlock (Build 99): KL_HANDS_FULL is the hands switch for any game. The kit-pinned C readers (the shim,
            // the Lua bridge, the aim and pose observers) know only KL_ALYX_HANDS_ONLY, so both are set, to the same
            // value.
            for key in ["KL_ALYX_HANDS_ONLY", "KL_HANDS_FULL", "KL_HANDS", "KL_HLA_POSE_OBSERVER"] {
                setenv(key, value, 1)
            }
            setenv("AIRLOCK_SESSION_INPUT", session.rawValue, 1)   // for the boot log's header, which opens after this
            NSLog("[airlock] input for this session: \(session.rawValue)")
            keepPlayersMovement()
        }
        // Airlock (Build 99): the profile in every launcher build, the controllers-only one (KLEPTON_NO_HANDS) too: its
        // door knobs and its `[hands] profile` line are the session's whatever plays, and a controller session logging
        // Alyx's default for another game would not compare with the same game on hands (session_scorecard --baseline).
        #if KL_ALYX_LAUNCHER
        applyHandsProfile()
        #endif
    }

    #if KL_ALYX_LAUNCHER
    /// The hidden developer switch for A/B sessions: "alyx" or "generic-shooter" plays that profile whatever the game.
    static let handsProfileKey = "airlock.handsProfile"

    /// Airlock (Build 99): the session's hands profile (KleptonHandsProfile.current), set before anything reads it.
    /// The controllers that freeze it are made when the immersive space opens, after boot; KLHandTune.shared, which
    /// reads KL_HAND_ROT/KL_HAND_POS, is a lazy static first touched by the first hand pose after Play, so neither may be
    /// touched before here.
    ///
    /// The profile is the package whose match.steamApp names the game (Alyx 546560: alyx; Fallout 4 VR 611660:
    /// fallout4vr, once a GameProfile can launch it); any other game plays _default-shooter for now. `handsProfileKey`
    /// overrides that choice, and Documents/hand-profiles/<id>.json, when present, is laid over the chosen profile (or
    /// the one its "base" names) as a developer override. A file that does not decode is skipped and named in the boot
    /// log after the `[hands] profile` line.
    /// Airlock (Build 100): last, the catch assist's hidden A/B switch: `airlock.catchAssist` false (`defaults write`, or
    /// `-airlock.catchAssist NO` as a launch argument) plays the chosen profile without `assists.catch`. Its hash then
    /// changes and the `[hands] profile` line says catch=off, so the scorecard tells the two kinds of session apart.
    static func applyHandsProfile() {
        let packaged = KleptonHandsProfile.packaged
        let app = Int(gameAppID)
        var profile = KleptonHandsProfile.forSteamApp(app, in: packaged)
        var source = "packaged"
        switch UserDefaults.standard.string(forKey: handsProfileKey) {
        case "alyx": profile = packaged["alyx"] ?? .alyx; source = "toggle"
        case "generic-shooter": profile = packaged["_default-shooter"] ?? .genericShooter; source = "toggle"
        default: break
        }
        var note: String?
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let file = docs.appendingPathComponent("hand-profiles/\(profile.id).json")
        if let data = try? Data(contentsOf: file) {
            do {
                profile = try KleptonHandsProfile.decode(data, known: packaged, fallback: profile)
                source = "override"
            } catch {
                note = "Documents/hand-profiles/\(file.lastPathComponent) not used: \(error)"
            }
        }
        let catchSetting = UserDefaults.standard.object(forKey: KleptonHandsProfile.catchAssistKey)
        if profile.assists.catch != nil && KleptonHandsProfile.catchSwitchedOff(catchSetting) {
            profile = profile.applyingCatchSwitch(catchSetting)
            NSLog("%@", "[airlock] catch assist off for this session (\(KleptonHandsProfile.catchAssistKey) is false)")
        }
        KleptonHandsProfile.current = profile
        KleptonHandsProfile.currentSource = source
        KleptonHandsProfile.currentNote = note
        setDoorKnobs(profile)
        // "%@" here and below: an override's id and values are its own text, and NSLog reads a '%' in its format.
        NSLog("%@", "[airlock] hands profile for this session: \(profile.id) rev \(profile.rev) sha \(profile.sha)"
                    + " (\(source))")
    }

    /// The env knobs the runtime already reads, each only when the profile sets it: a null leaves the runtime's default
    /// and whatever the bundled env file says (Alyx's profile sets none).
    private static func setDoorKnobs(_ p: KleptonHandsProfile) {
        func set(_ key: String, _ value: String?) {
            guard let value else { return }
            setenv(key, value, 1)
            NSLog("%@", "[airlock] hands profile sets \(key)=\(value)")
        }
        func triple(_ v: [Float]?) -> String? { v.map { $0.map { String($0) }.joined(separator: ",") } }
        set("KLVR_CONTROLLER_TYPE", p.doors.openvr.controllerType)
        set("KLVR_BINDING_FILE", p.doors.openvr.bindingFile)
        set("KLVR_REPORT_GAME_HZ", p.doors.openvr.reportGameHz.map { $0 ? "1" : "0" })
        set("KL_HAND_ROT_L", triple(p.pose.gripRotDeg?.left))
        set("KL_HAND_ROT_R", triple(p.pose.gripRotDeg?.right))
        set("KL_HAND_POS_L", triple(p.pose.gripPosM?.left))
        set("KL_HAND_POS_R", triple(p.pose.gripPosM?.right))
        set("KL_XR_GRIP_PITCH", p.doors.openxr.gripPitchDeg.map { String($0) })
        set("KL_XR_AIM_PITCH", p.doors.openxr.aimPitchDeg.map { String($0) })
    }
    #endif

    /// Airlock (Build 98): the player's own movement choice wins. While hlvr/save/personal.cfg is missing, the runtime
    /// treats the player as new and adds the bundled new-player default (KL_ALYX_NEWPLAYER_ARGS,
    /// `+hlvr_movetype_default 3`, continuous movement) to the game's command line, which overrides the saved
    /// choice. But the game keeps the player's options per save slot (hlvr/save/s0/personal.cfg), so every launch
    /// counted as new: a player who chose Blink got continuous movement, and point-to-teleport, which needs Blink or
    /// Shift, stayed off (Build 97 session, 2026-10-21: personal.cfg said 0, the game ran mode 4). The runtime's check
    /// is in the kit-pinned kl_alyx_app.c, so this takes the default back out of KL_ALYX_ARGS, which the runtime only
    /// reads at kl_app_boot, whenever any slot has the player's options.
    static func keepPlayersMovement() {
        guard let args = getenv("KL_ALYX_ARGS").map({ String(cString: $0) }),
              args.contains("+hlvr_movetype_default") else { return }
        let fm = FileManager.default
        let save = fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("alyx/assets/hlvr/save")
        let slots = (try? fm.contentsOfDirectory(at: save, includingPropertiesForKeys: nil)) ?? []
        guard slots.contains(where: { fm.fileExists(atPath: $0.appendingPathComponent("personal.cfg").path) }) else { return }
        let kept = args.replacingOccurrences(of: #"\s*\+hlvr_movetype_default\s+\d+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        if kept.isEmpty { unsetenv("KL_ALYX_ARGS") } else { setenv("KL_ALYX_ARGS", kept, 1) }
        NSLog("[airlock] the player's saved options exist: keeping their movement setting (no new-player default)")
    }
}

/// The PS VR2 Sense controllers and the tracking permissions.
struct ControllerState: Equatable {
    enum Access: Equatable { case notAsked, allowed, denied }

    struct Pad: Equatable {
        /// 0...1, when the controller reports it.
        var battery: Float?
        var charging = false
    }

    var left: Pad?
    var right: Pad?
    /// Controller tracking (ARKit `.accessoryTracking`).
    var access = Access.notAsked
    /// Hand tracking (ARKit `.handTracking`), for hands builds.
    var handAccess = Access.notAsked

    /// Sense controllers connected right now (the game needs both).
    var connected: Int { (left == nil ? 0 : 1) + (right == nil ? 0 : 1) }

    init(connected: Int = 0, access: Access = .notAsked, handAccess: Access = .notAsked) {
        left = connected >= 1 ? Pad(battery: 0.8) : nil
        right = connected >= 2 ? Pad(battery: 0.65) : nil
        self.access = access
        self.handAccess = handAccess
    }
}

/// What stands between the player and Play.
enum ControllerIssue: Equatable {
    case trackingDenied
    case handTrackingDenied
    case notConnected(Int)
}

extension LauncherModel {
    /// A host with no controllers to check can turn this off. Before visionOS 26 there is no Sense
    /// support, so nothing is checked there either.
    static var requiresControllers = true

    /// Whether this session plays with hands: settled at Play, so only meaningful from then on.
    /// Before Play, ask `inputMode`, which follows the controllers live.
    nonisolated static var handsOnly: Bool { AirlockInput.session == .hands }

    /// What Play would start with right now.
    var inputMode: InputMode {
        guard AirlockInput.handsAvailable else { return .controllers }
        switch inputChoice {
        case .hands: return .hands
        case .controllers: return .controllers
        case .auto:
            guard #available(visionOS 26.0, *) else { return .hands }
            return controllers.connected >= 2 && controllers.access != .denied ? .controllers : .hands
        }
    }

    var controllerIssue: ControllerIssue? {
        switch inputMode {
        case .hands:
            return controllers.handAccess == .denied ? .handTrackingDenied : nil
        case .controllers:
            guard Self.requiresControllers, #available(visionOS 26.0, *) else { return nil }
            if controllers.access == .denied { return .trackingDenied }
            if controllers.connected < 2 { return .notConnected(controllers.connected) }
            return nil
        }
    }

    /// Watches the Sense controllers now and whenever one connects or drops, so the page (and Auto)
    /// follows them the moment they turn on. Battery levels have no notification; they're read again
    /// every half minute.
    func watchControllers() {
        guard #available(visionOS 26.0, *) else { return }
        countControllers()
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            _ = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                let model = self
                MainActor.assumeIsolated { model?.countControllers() }
            }
        }
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                self?.countControllers()
            }
        }
        refreshControllerAccess()
    }

    @available(visionOS 26.0, *)
    private func countControllers() {
        var left: ControllerState.Pad?, right: ControllerState.Pad?
        for c in GCController.controllers() where c.productCategory == GCProductCategorySpatialController {
            let pad = ControllerState.Pad(battery: c.battery.map { $0.batteryLevel },
                                          charging: c.battery?.batteryState == .charging)
            // The hand is in the vendor name: "PlayStation VR2 Sense Controller (L)".
            if (c.vendorName ?? "").hasSuffix("(L)") { left = pad } else if right == nil { right = pad } else { left = pad }
        }
        if controllers.left != left || controllers.right != right {
            controllers.left = left
            controllers.right = right
            NSLog("[launcher] Sense controllers connected: \(controllers.connected)")
        }
    }

    /// The permissions as they stand, without asking: at start, and on coming back from Settings.
    func refreshControllerAccess() {
        guard DemoState.current == nil, #available(visionOS 26.0, *) else { return }
        Task {
            var kinds: [ARKitSession.AuthorizationType] = [.accessoryTracking]
            if AirlockInput.handsAvailable { kinds.append(.handTracking) }
            let status = await Self.arSession.queryAuthorization(for: kinds)
            controllers.access = .init(status[.accessoryTracking])
            if AirlockInput.handsAvailable { controllers.handAccess = .init(status[.handTracking]) }
        }
    }

    /// Asks for the tracking `mode` needs if nobody has yet, so the system's dialog appears here,
    /// after Play, rather than as the game starts. False if it's turned off.
    func allowTracking(for mode: InputMode) async -> Bool {
        guard DemoState.current == nil, #available(visionOS 26.0, *) else { return true }
        let kind: ARKitSession.AuthorizationType = mode == .hands ? .handTracking : .accessoryTracking
        if mode == .controllers && !Self.requiresControllers { return true }
        let status = await Self.arSession.requestAuthorization(for: [kind])
        let access = ControllerState.Access(status[kind])
        if mode == .hands { controllers.handAccess = access } else { controllers.access = access }
        return access == .allowed
    }

    private static let arSession = ARKitSession()
}

private extension ControllerState.Access {
    init(_ status: ARKitSession.AuthorizationStatus?) {
        switch status {
        case .allowed?: self = .allowed
        case .denied?: self = .denied
        default: self = .notAsked
        }
    }
}

/// Beside Play while it waits: what's missing, in a line, and how to fix it.
struct ControllerStatus: View {
    let issue: ControllerIssue
    let state: ControllerState

    var body: some View {
        HStack(spacing: 20) {
            switch issue {
            case .handTrackingDenied:
                Image(systemName: "hand.raised.slash.fill").font(.largeTitle).foregroundStyle(Brand.warm)
            default:
                SenseControllers(state: state, waiting: issue != .trackingDenied)
                    .overlay(alignment: .bottomTrailing) {
                        if issue == .trackingDenied {
                            Image(systemName: "lock.fill")
                                .font(.caption.weight(.bold))
                                .padding(6)
                                .background(Brand.warm, in: .circle)
                                .offset(x: 6, y: 4)
                        }
                    }
            }
            VStack(alignment: .leading, spacing: 4) {
                switch issue {
                case .notConnected(let n):
                    Text(n == 1 ? "Turn on the other controller" : "Turn on both controllers")
                        .font(.title3.weight(.semibold))
                    Text(n == 1 ? "Press its PS button." : "Press the PS button on each.")
                        .font(.callout).foregroundStyle(.secondary)
                    Text("Or switch Input to Hands.")
                        .font(.callout).foregroundStyle(.tertiary)
                case .trackingDenied, .handTrackingDenied:
                    Text(issue == .trackingDenied ? "Controller tracking is off" : "Hand tracking is off")
                        .font(.title3.weight(.semibold))
                    Button("Open Settings") { openSettings() }
                        .buttonStyle(.bordered)
                        .padding(.top, 4)
                }
            }
        }
        .animation(.easeInOut(duration: 0.3), value: state.connected)
    }
}

func openSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
}

/// Two PS VR2 Sense controllers, drawn: lit when connected, softly pulsing while they're awaited.
struct SenseControllers: View {
    var state: ControllerState
    var waiting = true
    var size: CGFloat = 1
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 4 * size) {
            SenseController(left: true, size: size).foregroundStyle(color(lit: state.left != nil))
            SenseController(left: false, size: size).foregroundStyle(color(lit: state.right != nil))
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.1).repeatForever()) { pulse = true }
        }
    }

    private func color(lit: Bool) -> Color {
        if lit { return Brand.hull }
        return .white.opacity(waiting && pulse ? 0.5 : 0.2)
    }
}

/// One controller: the ring that wraps the back of the hand, over a grip that leans outward.
struct SenseController: View {
    var left: Bool
    var size: CGFloat = 1

    var body: some View {
        ZStack(alignment: .top) {
            Circle()
                .trim(from: 0.14, to: 0.86)
                .stroke(style: StrokeStyle(lineWidth: 5 * size, lineCap: .round))
                .rotationEffect(.degrees(90))
                .frame(width: 30 * size, height: 30 * size)
            Capsule()
                .frame(width: 10 * size, height: 26 * size)
                .offset(y: 25 * size)
        }
        .rotationEffect(.degrees(left ? -14 : 14))
        .frame(width: 34 * size, height: 56 * size)
    }
}

/// One controller's line in the Input sheet: drawn, named, and its battery.
struct PadRow: View {
    var left: Bool
    var pad: ControllerState.Pad?

    var body: some View {
        HStack(spacing: 14) {
            SenseController(left: left, size: 0.6)
                .foregroundStyle(pad == nil ? Color.white.opacity(0.25) : Brand.hull)
            VStack(alignment: .leading, spacing: 2) {
                Text(left ? "Left controller" : "Right controller").font(.headline)
                Text(pad == nil ? "Off" : "Connected").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if let pad, let level = pad.battery {
                Label("\(Int((level * 100).rounded()))%", systemImage: batterySymbol(level, charging: pad.charging))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(level < 0.15 && !pad.charging ? Brand.warm : .secondary)
            }
        }
    }

    private func batterySymbol(_ level: Float, charging: Bool) -> String {
        if charging { return "battery.100percent.bolt" }
        switch level {
        case ..<0.15: return "battery.0percent"
        case ..<0.4: return "battery.25percent"
        case ..<0.65: return "battery.50percent"
        case ..<0.9: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}
