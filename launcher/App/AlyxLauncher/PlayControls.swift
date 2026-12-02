import SwiftUI
import SteamLauncherKit

/// A packaged game's one big button and its one line of status: whatever comes next (Install, then
/// Play), so a first-time player never has to look for it. Saves sync on their own (see
/// `LauncherModel.play`), so there is nothing to manage here.
struct PlayControls: View {
    @EnvironmentObject var model: LauncherModel
    var onPlay: () -> Void
    @State private var showRoomSetup = false
    #if KL_ALYX_LAUNCHER
    @AppStorage(KleptonRoomTracking.preferenceKey) private var roomAnchorID=""
    #endif

    var body: some View {
        HStack(alignment: .center, spacing: 28) {
            actionButton
                .transition(.scale(scale: 0.9).combined(with: .opacity))
                .id(stage)
            status
                .transition(.opacity)
                .id(statusStage)
        }
        .frame(height: 84)
        .animation(.spring(duration: 0.5), value: stage)
        #if KL_ALYX_LAUNCHER
        .sheet(isPresented: $showRoomSetup) { RoomSheet(onPlay: onPlay).environmentObject(model) }
        #endif
    }

    /// Which button is showing, for the hand-off animation between them (not every progress tick).
    private var stage: String {
        switch model.install {
        case .unknown, .preparing: return "wait"
        case .notInstalled: return "install"
        case .downloading: return "downloading"
        case .paused: return "paused"
        case .installed(true): return "update"
        case .installed(false):
            if model.preparing != nil { return "preparing" }
            if model.launching { return "launching" }
            return model.controllerIssue == nil ? "play-\(model.inputMode.rawValue)" : "controllers"
        case .failed: return "failed"
        }
    }

    /// Which status is showing: the button's stage, and while it reads Play, where the saves are (not every file).
    private var statusStage: String {
        guard stage.hasPrefix("play") || stage == "launching" else { return stage }
        switch model.saves {
        case .syncing: return stage + "-saves"
        case .failed: return stage + "-offline"
        default: return stage
        }
    }

    private var busy: Bool { model.launching || model.preparing != nil }

    @ViewBuilder private var actionButton: some View {
        switch model.install {
        case .unknown, .preparing:
            Button {} label: { spinner }
                .bigButton()
                .disabled(true)
        case .notInstalled:
            Button { model.startInstall() } label: { actionLabel("Install", "arrow.down") }
                .bigButton()
                .disabled(!model.hasRoomForInstall)
        case .failed:
            Button { model.startInstall() } label: { actionLabel("Try Again", "arrow.clockwise") }
                .bigButton()
        case .downloading:
            // While downloading the progress is the news, so Pause steps back to a quiet button.
            Button { model.pauseInstall() } label: { actionLabel("Pause", "pause.fill") }
                .bigButton(prominent: false)
        case .paused:
            Button { model.startInstall() } label: { actionLabel("Resume", "arrow.down") }
                .bigButton()
        case .installed(let update):
            if update {
                Button { model.startInstall() } label: { actionLabel("Update", "arrow.down") }
                    .bigButton()
            } else {
                // The accent pill, a soft glow and the boldest type on the page: the moment it's all for.
                // While something's missing it waits, unlit, and lights up by itself when it's fixed.
                let ready = model.controllerIssue == nil
                Button {
                    #if KL_ALYX_LAUNCHER
                    let hands = model.inputMode == .hands
                    if hands && !KleptonHandTravel.automaticRoomEnabled && KleptonHandTravel.enabled && UUID(uuidString:roomAnchorID)==nil {showRoomSetup = true}
                    else {KleptonHandTravel.setRoomMode(hands);model.play(onPlay)}
                    #else
                    model.play(onPlay)
                    #endif
                } label: {
                    if busy { spinner }
                    else { actionLabel("Play", "play.fill", weight: .bold) }
                }
                .bigButton()
                .disabled(!ready || model.preparing != nil)
                .shadow(color: Brand.accent.opacity(ready && !busy ? 0.45 : 0), radius: 24)
            }
        }
    }

    static let buttonWidth: CGFloat = 200

    /// A spinner in a button exactly the size of a labelled one, so the row doesn't jump.
    private var spinner: some View {
        actionLabel("Play", "play.fill").hidden().overlay { ProgressView() }
    }

    /// Icon and word at one size, so the glyph sits on the text's line. Every state's button is
    /// the same size, so one turns into the next without the row moving.
    private func actionLabel(_ title: String, _ symbol: String, weight: Font.Weight = .semibold) -> some View {
        Label(title, systemImage: symbol)
            .font(.title2.weight(weight))
            .frame(width: Self.buttonWidth)
    }

    @ViewBuilder private var status: some View {
        switch model.install {
        case .notInstalled:
            if model.hasRoomForInstall {
                Text("\(model.downloadBytes.bytes) download").font(.title3).foregroundStyle(.secondary)
            } else {
                Label("Needs \(model.downloadBytes.bytes) of free space", systemImage: "externaldrive.badge.exclamationmark")
                    .font(.title3).foregroundStyle(Brand.warm)
            }
        case .downloading(let p):
            DownloadStatus(progress: p, paused: false)
        case .paused(let p):
            DownloadStatus(progress: p, paused: true)
        case .installed(updateAvailable: false):
            if let preparing = model.preparing {
                PreparingStatus(preparing: preparing)
            } else if model.launching {
                if case .syncing(let p) = model.saves {
                    SavesStatus(progress: p, launching: true)
                } else {
                    SavesStatus(progress: CloudSync.Progress(stage: .checking), launching: true)
                }
            } else if let issue = model.controllerIssue {
                ControllerStatus(issue: issue, state: model.controllers)
            } else if case .syncing(let p) = model.saves {
                SavesStatus(progress: p, launching: false)
            } else {
                PlayingWith(mode: model.inputMode, auto: AirlockInput.handsAvailable && model.inputChoice == .auto)
            }
        case .installed(updateAvailable: true):
            Text("A new version is ready").font(.title3).foregroundStyle(.secondary)
        case .failed(let msg):
            Label(msg, systemImage: "exclamationmark.circle.fill").font(.title3).foregroundStyle(Brand.warm)
        default:
            EmptyView()
        }
    }
}

#if KL_ALYX_LAUNCHER
/// Room awareness (automatic) or the saved square (legacy), for hand play.
struct RoomSheet: View {
    @EnvironmentObject var model: LauncherModel
    var onPlay: () -> Void

    var body: some View {
        if KleptonHandTravel.automaticRoomEnabled {KleptonRoomAwarenessSheet()}
        else {
            KleptonRoomSetupSheet(onPlayWithoutRoom:model.preparing==nil && !model.launching ? {
                KleptonHandTravel.setRoomMode(false);model.play(onPlay)
            }:nil)
        }
    }
}
#endif

/// Beside Play when it's ready: what the game will start with, so nobody is surprised in the headset.
private struct PlayingWith: View {
    let mode: InputMode
    let auto: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: mode.symbol)
                .font(.title2)
                .foregroundStyle(Brand.accent)
                .frame(width: 48, height: 48)
                .background(Brand.accent.opacity(0.14), in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text("Playing with \(mode.title.lowercased())").font(.title3.weight(.semibold))
                Text(auto ? (mode == .hands ? "Turn on both controllers to switch" : "Picked because both are on")
                          : "Change it under Input")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .contentTransition(.opacity)
    }
}

// MARK: Input

/// How to play: Auto, Controllers or Hands, as three cards, and below them how things stand right
/// now — each controller and its battery, and the two tracking permissions.
struct InputPanel: View {
    @EnvironmentObject var model: LauncherModel

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 14) {
                ForEach(InputChoice.allCases) { choice in
                    ChoiceCard(choice: choice, selected: model.inputChoice == choice,
                               available: AirlockInput.handsAvailable || choice == .controllers) {
                        withAnimation(.spring(duration: 0.35)) { model.inputChoice = choice }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("RIGHT NOW").font(.caption.weight(.bold)).tracking(1.6).foregroundStyle(.secondary)
                    Spacer()
                    Label("Play starts with \(model.inputMode.title.lowercased())", systemImage: model.inputMode.symbol)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Brand.accent)
                        .contentTransition(.opacity)
                }
                PadRow(left: true, pad: model.controllers.left)
                PadRow(left: false, pad: model.controllers.right)
                Divider()
                AccessRow(title: "Controller tracking", access: model.controllers.access)
                if AirlockInput.handsAvailable {
                    AccessRow(title: "Hand tracking", access: model.controllers.handAccess)
                }
            }
            .padding(20)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))

            Text("New controllers? Pair each one once in Settings › Bluetooth. After that, a press of the PS button turns it on. Airlock locks the input in when you press Play and keeps it until the game closes.")
                .font(.callout)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ChoiceCard: View {
    let choice: InputChoice
    let selected: Bool
    let available: Bool
    let pick: () -> Void

    var body: some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: choice.symbol)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(selected ? .white : Brand.accent)
                        .frame(width: 46, height: 46)
                        .background(selected ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(Brand.accent.opacity(0.14)), in: .circle)
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selected ? Brand.accent : .secondary)
                }
                Text(choice.title).font(.title3.weight(.bold))
                Text(available ? choice.blurb : "Not in this build.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 168, alignment: .topLeading)
            .background(selected ? Brand.accent.opacity(0.12) : Color.white.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(selected ? Brand.accent : Color.white.opacity(0.12), lineWidth: selected ? 2 : 1)
            }
            .contentShape(.hoverEffect, .rect(cornerRadius: 22))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .disabled(!available)
        .opacity(available ? 1 : 0.45)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct AccessRow: View {
    let title: String
    let access: ControllerState.Access

    var body: some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            switch access {
            case .allowed:
                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(Brand.hull)
            case .notAsked:
                Text("Asked at Play").foregroundStyle(.secondary)
            case .denied:
                Button { openSettings() } label: { Label("Off · Open Settings", systemImage: "exclamationmark.triangle.fill") }
                    .buttonStyle(.bordered)
                    .tint(Brand.warm)
            }
        }
        .font(.callout)
    }
}

// MARK: Controls

/// The Sense controllers' layout in Half-Life: Alyx: the game's own default bindings
/// (bindings_touch.json, the layout Klepton presents the Sense pair as), right hand on the gun.
struct ControllerControlsSheet: View {
    @Environment(\.dismiss) private var dismiss

    private let rows: [(glyph: String, name: String, does: String)] = [
        ("R2 / L2", "Trigger", "Fire · use things · lock onto an item with the gravity gloves"),
        ("R1 / L1", "Grip", "Grab. To pull an item with the gravity gloves, aim at it, hold grip, then flick your wrist."),
        ("◉ R", "Right stick", "Turn left or right · push up to climb · push down to jump · click to switch weapons"),
        ("◉ L", "Left stick", "Push to aim a teleport, release to go; in continuous mode it walks · click to change height"),
        ("✕", "Cross, right", "Eject the magazine · open the shotgun · arm a grenade"),
        ("○", "Circle, right", "Reload · release the slide · double-press for burst fire"),
        ("□", "Square, left", "Health syringe · arm a grenade · laser sight"),
        ("△", "Triangle, left", "Game menu (Options works too)"),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Half-Life: Alyx's own layout, with your right hand on the gun. Left-handed? Switch the dominant hand in the game's options and the layout mirrors.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 6)
                    ForEach(rows, id: \.name) { row in
                        HStack(alignment: .top, spacing: 16) {
                            Text(row.glyph)
                                .font(.headline.monospaced())
                                .foregroundStyle(Brand.accent)
                                .frame(width: 92, height: 40)
                                .background(Brand.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.name).font(.headline)
                                Text(row.does).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(28)
            }
            .navigationTitle("Controller layout")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .frame(width: 680, height: 700)
    }
}

struct HandControlsSheet: View {
    @Environment(\.dismiss) private var dismiss
    #if KL_ALYX_LAUNCHER
    @AppStorage(KleptonHandTriggerMode.preferenceKey) private var triggerMode = KleptonHandTriggerMode.defaultMode.rawValue
    @AppStorage(KleptonHandTravel.preferenceKey) private var pointTeleport=true
    @AppStorage(KleptonPewPew.preferenceKey) private var pewPew=true
    @State private var captureAction = "unlabelled"
    @State private var captureStatus = "Recording is off."
    @State private var captureActive = false
    @State private var shootingCaptureStatus = "Shooting recording is off."
    @State private var shootingCaptureActive = false
    @State private var shootingCaptureCanArm = true
    #endif

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Open both hands before starting. Keep them where the headset can see them.")
                        .font(.title3)
                    #if KL_ALYX_LAUNCHER
                    Toggle("Pew pew firing",isOn:$pewPew)
                    if pewPew {
                        control("Pew pew", "Keep your thumb extended and your other fingers comfortably curled. Point your index finger to arm, bend it to shoot, then straighten it to reset. Menu and object-use pinches stay separate.")
                    }
                    if !pewPew {
                        Picker("Trigger", selection: $triggerMode) {
                            Text("Thumb–index pinch").tag(KleptonHandTriggerMode.pinch.rawValue)
                            Text("Index curl (experimental)").tag(KleptonHandTriggerMode.indexCurl.rawValue)
                        }
                    }
                    control(pewPew ? "Select or use":"Select or fire", pewPew || triggerMode == KleptonHandTriggerMode.pinch.rawValue
                        ? "Pinch your thumb and index finger. A palm-facing pinch may also open visionOS controls."
                        : "Keep your thumb out to the side. Point your index finger, then curl it to select or fire. Straighten it to release. After grabbing, point once before firing.")
                    if !pewPew && triggerMode == KleptonHandTriggerMode.indexCurl.rawValue {
                        Text("Curl can miss presses. Choose Thumb–index pinch if selection or firing stops working.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Text("Keep your palm facing sideways or down during play. visionOS reserves palm-facing gestures for Home and Control Center. Trigger changes apply on your next Play.")
                        .font(.callout).foregroundStyle(.secondary)
                    #else
                    control("Use or fire", "Pinch your thumb and index finger.")
                    #endif
                    control("Grab", "Close your middle, ring and little fingers.")
                    control("Reload / release slide", "Pinch your thumb and middle finger on your weapon hand. After inserting a pistol magazine, this also requests slide release. Open the fingers between presses.")
                    control("Menu", "Pinch your left thumb and little finger. With point-to-teleport on, your other thumb-to-middle pinch is reserved for teleporting and cancelling.")
                    control("Eject a used magazine", "On your gun hand, separate your thumb from your fingers, then pinch thumb to ring finger—the finger next to your little finger. Keep your pointer clear of your thumb. Separate thumb and ring before pressing again. Alyx uses this same control to open other weapons’ chambers.")
                    control("Reloading the pistol", "Eject the used magazine with gun-hand thumb to ring. Use the other hand to retrieve and seat a fresh magazine. Then pinch gun-hand thumb to middle to release the slide, or operate the slide with your other hand. Keep holding the gun throughout.")
                    control("Weapons and gadgets", "On your right hand, pinch your thumb and little finger and hold: the weapon selector opens. Move your hand onto a weapon or the multitool, then let go. (Left-handed: touch your thumb to your open palm on your weapon hand.)")
                    #if KL_ALYX_LAUNCHER
                    control("Walk", "Room awareness maps your surroundings automatically. Soft cues appear near mapped surfaces, and passthrough reveals close or uncertain space.")
                    if pointTeleport {
                        control("Turn", "Close your weapon-hand fist, rest your thumb on top, then slide it sideways.")
                    } else {
                        control("Move or turn", "Close your fist, rest your thumb on top, then slide it. With the default game bindings, your weapon hand turns and your other hand moves.")
                    }
                    #else
                    control("Move or turn", "Close your fist, rest your thumb on top, then slide it. With the default game bindings, your weapon hand turns and your other hand moves.")
                    #endif
                    #if KL_ALYX_LAUNCHER
                    Toggle("Point to teleport (preview)",isOn:$pointTeleport)
                    if pointTeleport {
                        control("Point to teleport", "Choose Blink or Shift in Alyx’s movement settings. Point your other index finger at the floor, hold thumb to middle finger, then release. Keep your grip while aiming; bend your pointing index finger to cancel.")
                        Text("Bend your pointing finger to cancel. Walk within the mapped clear space. Changes apply on your next Play.").font(.callout).foregroundStyle(.secondary)
                    }
                    #endif
                    Text("Open your hand to stop. If tracking is lost, open your fingers before making another gesture.")
                        .foregroundStyle(.secondary)
                    #if KL_ALYX_LAUNCHER
                    Divider()
                    DisclosureGroup("Shooting diagnostics") {
                        VStack(alignment:.leading,spacing:12) {
                            Text("Record up to 30 seconds once Alyx activates weapon controls to help investigate trigger pulls. This saves hand movement, timing, trigger decisions and the game’s firing inputs locally on your headset. No camera images or automatic upload.")
                                .font(.callout).foregroundStyle(.secondary)
                            Button(shootingCaptureActive ? "Stop shooting recording":"Record shooting check") {
                                if KleptonPewTraceCapture.shared.active {
                                    KleptonPewTraceCapture.shared.finish(reason:.userStopped)
                                } else {
                                    guard !KleptonHandCapture.shared.active else {
                                        shootingCaptureStatus="Stop the hand-movement recording before starting a shooting check."
                                        return
                                    }
                                    guard KleptonFireTraceIntegration.shared.canArm else {
                                        shootingCaptureStatus=KleptonFireTraceIntegration.shared.status
                                        return
                                    }
                                    do {
                                        let identity=try KleptonPewTraceConfiguration.identity(pewEnabled:pewPew)
                                        try KleptonPewTraceCapture.shared.arm(identity:identity)
                                    } catch {
                                        shootingCaptureStatus=KleptonPewTraceCapture.shared.canArm
                                            ? "Shooting recording isn’t available in this build."
                                            : KleptonPewTraceCapture.shared.status
                                        return
                                    }
                                }
                                shootingCaptureActive=KleptonPewTraceCapture.shared.active
                                shootingCaptureCanArm=KleptonFireTraceIntegration.shared.canArm
                                shootingCaptureStatus=KleptonFireTraceIntegration.shared.status
                            }
                            .disabled(!shootingCaptureActive && (captureActive || !shootingCaptureCanArm || !pewPew))
                            Text(shootingCaptureStatus).font(.callout).foregroundStyle(.secondary)
                        }
                        .padding(.top,8)
                    }
                    Divider()
                    Text("Help improve your hand controls").font(.headline)
                    Text("Optionally record 30 seconds of hand movement during your next play session. Saved on this headset, with no camera video or automatic upload.")
                        .foregroundStyle(.secondary)
                    Picker("Practice action", selection: $captureAction) {
                        Text("Free practice").tag("unlabelled")
                        Text("Relaxed hands").tag("relaxed")
                        Text("Pointing").tag("point")
                        Text("Pinching").tag("pinch")
                        Text("Grabbing").tag("grip")
                        Text("Releasing").tag("release")
                    }
                    Button(captureActive ? "Cancel recording" : "Record next 30 seconds of play") {
                        if KleptonHandCapture.shared.active { KleptonHandCapture.shared.finish() }
                        else {
                            guard KleptonPewTraceCapture.shared.canArm else {
                                captureStatus="Stop the shooting check before starting a hand-movement recording."
                                return
                            }
                            try? KleptonHandCapture.shared.arm(action: captureAction)
                        }
                        captureActive = KleptonHandCapture.shared.active
                        captureStatus = KleptonHandCapture.shared.status
                    }
                    .disabled(!captureActive && !shootingCaptureCanArm)
                    Text(captureStatus).font(.callout).foregroundStyle(.secondary)
                    #endif
                }
                .padding(28)
            }
            .navigationTitle("Hand controls")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .frame(width: 620, height: 680)
        #if KL_ALYX_LAUNCHER
        .task {
            while !Task.isCancelled {
                captureStatus = KleptonHandCapture.shared.status
                captureActive = KleptonHandCapture.shared.active
                shootingCaptureStatus=KleptonFireTraceIntegration.shared.status
                shootingCaptureActive=KleptonPewTraceCapture.shared.active
                shootingCaptureCanArm=KleptonFireTraceIntegration.shared.canArm
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        #endif
    }

    private func control(_ title: String, _ instruction: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.headline)
            Text(instruction).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Time left first (what people want to know), the bar, and the one thing a first-timer
/// wonders: whether they have to keep the window open.
private struct DownloadStatus: View {
    let progress: DownloadProgress
    let paused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(headline).font(.title3.weight(.semibold))
                Spacer()
                Text("\(Int(progress.fraction * 100))%")
                    .font(.title3.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            ProgressView(value: progress.fraction)
            Text(paused ? "\(progress.doneBytes.bytes) of \(progress.totalBytes.bytes)"
                        : "Keeps downloading if you close this window")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(width: 420)
    }

    private var headline: String {
        if paused { return "Paused" }
        if let left = progress.secondsLeft { return timeLeftText(left) }
        return "Downloading"
    }
}

/// After Play, while the game gets ready: what's happening, how far along, and the one thing to know.
/// The game app drives it through `LauncherModel.preparing`.
private struct PreparingStatus: View {
    let preparing: LauncherModel.Preparing

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(preparing.title).font(.title3.weight(.semibold))
                Spacer()
                Text(howLong)
                    .font(.title3.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            ProgressView(value: min(max(preparing.fraction, 0), 1))
            Text(preparing.firstTimeOnly ? "First time only · Keep this window open" : "Keep this window open")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(width: 420)
    }

    /// Time left when the game can tell, else how far along.
    private var howLong: String {
        guard let left = preparing.secondsLeft else { return "\(Int(preparing.fraction * 100))%" }
        return left < 60 ? "Almost done" : timeLeftText(left)
    }
}

extension Button {
    /// The page's one big button: Glovebox's white pill, or glass when it isn't the point.
    func bigButton(prominent: Bool = true) -> some View {
        buttonStyle(PillButtonStyle(prominent: prominent))
    }
}

/// The account menu's "Licenses": the license texts of everything the app carries (tools/licenses.py).
struct LicensesSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                Text(LicensesText.all)
                    .font(.system(.footnote, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
            }
            .navigationTitle("Licenses")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
            }
        }
        .frame(minWidth: 720, minHeight: 560)
    }
}

/// Saves on their way to or from Steam Cloud (Glovebox 0.1.5): what's happening, how far along, and always moving,
/// so it's plain the launcher is at work. After Play it's what the game waits for, which is usually only the quick look
/// at the cloud: the sync that started with the launcher has brought the saves by then.
private struct SavesStatus: View {
    let progress: CloudSync.Progress
    let launching: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol)
                    .foregroundStyle(Brand.hull)
                    .symbolEffect(.pulse, options: .repeating)
                    .accessibilityHidden(true)
                Text(headline).font(.title3.weight(.semibold))
                Spacer()
                if progress.total > 0 {
                    Text("\(progress.done) of \(progress.total)")
                        .font(.title3.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
            }
            if progress.total > 0 {
                ProgressView(value: Double(progress.done), total: Double(progress.total))
            } else {
                SweepingBar()
            }
            Text(launching ? "Your latest saves, then the game" : "Steam Cloud · Play anytime")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(width: 420)
        .animation(.easeOut(duration: 0.35), value: progress)
        .accessibilityElement(children: .combine)
    }

    private var headline: String {
        switch progress.stage {
        case .checking: return launching ? "Checking Steam Cloud" : "Syncing saves"
        case .downloading: return "Downloading saves"
        case .uploading: return "Uploading saves"
        }
    }

    private var symbol: String {
        switch progress.stage {
        case .checking: return "arrow.triangle.2.circlepath.icloud"
        case .downloading: return "icloud.and.arrow.down"
        case .uploading: return "icloud.and.arrow.up"
        }
    }
}

/// A progress bar for work with no count yet: a glow sweeping along the track, so it never sits still.
private struct SweepingBar: View {
    @State private var sweep = false

    var body: some View {
        ProgressView(value: 0)
            .overlay {
                GeometryReader { g in
                    Capsule()
                        .fill(.tint)
                        .frame(width: g.size.width * 0.3)
                        .offset(x: sweep ? g.size.width : -g.size.width * 0.3)
                }
                .clipShape(.capsule)
            }
            .onAppear {
                withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: false)) { sweep = true }
            }
            .accessibilityLabel("In progress")
    }
}
