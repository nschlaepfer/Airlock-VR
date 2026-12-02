import Foundation
import SteamLauncherKit

/// Fixed screens for screenshots and design review, without a Steam account:
/// launch with `-demo signin|toolong|revealed|approve|code|checking|notowned|install|downloading|share|ready|hands|controllers|denied|preparing|inputsheet|controlsheet|candidate|settings|diagnostics|savesync|saves|savesplay`.
enum DemoState: String {
    case signin, approve, code, checking, notowned, install, downloading, ready
    /// The sign-in form with far more in the password field than a password, hidden and shown.
    case toolong, revealed
    /// The download, a few seconds in: the one question about stutter reports.
    case share
    /// The account menu's Share Diagnostics, open (`-demo diagnostics`).
    case diagnostics
    /// Play waiting: the controllers are off, or tracking them was turned off.
    case controllers, denied
    /// After Play, while the game gets its graphics ready.
    case preparing
    /// Ready, Auto with no controllers on: Play starts with hands.
    case hands
    /// The Input tab, and the controller layout open over it.
    case inputsheet, controlsheet
    /// A candidate game selected in the library; the Settings tab.
    case candidate, settings
    /// Saves: syncing as the launcher opens; after Play, downloading; and after Play from the quick look at the cloud
    /// to the last download, over and over (for a recording).
    case savesync, saves, savesplay

    /// Screens of someone who has played before, whom the first-time steps don't show for (a demo has no game installed).
    var returningPlayer: Bool { [.savesync, .saves, .savesplay].contains(self) }

    static var current: DemoState? {
        // Simulator only: the demo fakes a signed-in account that owns the game, so a device build never
        // honours it, whatever its launch arguments say.
        #if !targetEnvironment(simulator)
        return nil
        #else
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-demo"), i + 1 < args.count { return DemoState(rawValue: args[i + 1]) }
        return ProcessInfo.processInfo.environment["LAUNCHER_DEMO"].flatMap(DemoState.init)
        #endif
    }

    @MainActor
    func apply(to m: LauncherModel) {
        m.accountName = "gordon_freeman"
        m.buildID = 25_487_405
        m.downloadBytes = 67_386_000_000
        m.freeSpace = 181_200_000_000
        m.controllers = ControllerState(connected: 2, access: .allowed, handAccess: .allowed)
        m.inputChoice = .auto
        m.library = Self.sampleLibrary
        m.libraryScan = .done
        if self == .candidate { m.selectedApp = 1_079_800 }
        // Only `share` asks about stutter reports; every other screen already has an answer.
        m.shareStutters = self == .share ? nil : true
        m.saves = .synced
        switch self {
        case .signin, .toolong, .revealed:
            m.phase = .signIn
        case .approve:
            m.phase = .signIn
            m.signInStep = .approveInApp(canEnterCode: true)
        case .code:
            m.phase = .signIn
            m.signInStep = .enterCode(email: nil)
        case .checking:
            m.phase = .checkingOwnership
        case .notowned:
            m.phase = .notOwned
        case .install:
            m.phase = .library
            m.install = .notInstalled
        case .downloading, .share:
            m.phase = .library
            var p = DownloadProgress()
            p.totalBytes = 67_386_000_000
            p.doneBytes = 23_918_000_000
            p.bytesPerSecond = 61_400_000
            p.totalFiles = 1_842
            p.doneFiles = 611
            m.install = .downloading(p)
        case .hands:
            m.phase = .library
            m.install = .installed(updateAvailable: false)
            m.controllers = ControllerState(connected: 0, access: .notAsked, handAccess: .allowed)
        case .inputsheet, .controlsheet, .candidate, .settings:
            m.phase = .library
            m.install = .installed(updateAvailable: false)
            m.controllers = ControllerState(connected: 1, access: .allowed, handAccess: .allowed)
        case .ready, .diagnostics:
            m.phase = .library
            m.install = .installed(updateAvailable: false)
        case .controllers:
            m.phase = .library
            m.install = .installed(updateAvailable: false)
            m.inputChoice = .controllers
            m.controllers = ControllerState(connected: 1, access: .allowed, handAccess: .allowed)
        case .denied:
            m.phase = .library
            m.install = .installed(updateAvailable: false)
            m.controllers.access = .denied
        case .preparing:
            m.phase = .library
            m.install = .installed(updateAvailable: false)
            m.preparing = LauncherModel.Preparing(fraction: 0.42, secondsLeft: 95)
        case .savesync:
            m.phase = .library
            m.install = .installed(updateAvailable: false)
            m.saves = .syncing(CloudSync.Progress(stage: .downloading, done: 3, total: 7))
        case .saves:
            m.phase = .library
            m.install = .installed(updateAvailable: false)
            m.launching = true
            m.saves = .syncing(CloudSync.Progress(stage: .downloading, done: 2, total: 5))
        case .savesplay:
            m.phase = .library
            m.install = .installed(updateAvailable: false)
            Task { @MainActor in
                // Play pressed after a PC session: the quick look finds new saves, three come down, the game starts.
                func step(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
                while true {
                    m.launching = false
                    m.saves = .synced
                    await step(2)
                    m.launching = true
                    m.saves = .syncing(CloudSync.Progress(stage: .checking))
                    await step(1.6)
                    for done in 0...3 {
                        m.saves = .syncing(CloudSync.Progress(stage: .downloading, done: done, total: 3))
                        await step(0.7)
                    }
                    m.saves = .synced
                    m.launching = false
                    m.preparing = LauncherModel.Preparing(fraction: 0, secondsLeft: nil, firstTimeOnly: false, title: "Starting")
                    await step(2)
                    m.preparing = nil
                }
            }
        }
    }

    /// The tab the shell opens on.
    var tab: AirlockShell.Tab {
        switch self {
        case .inputsheet, .controlsheet: return .input
        case .settings, .diagnostics: return .settings
        default: return .library
        }
    }

    /// A library for screenshots: real VR games with Steam's real platform lists (`steamctl vrinfo`,
    /// 2026-10-17), not anyone's account.
    static let sampleLibrary: [LibraryGame] = [
        .init(appID: 546_560, name: "Half-Life: Alyx", vrOnly: true, platforms: ["windows", "linux"]),
        .init(appID: 448_280, name: "Job Simulator", vrOnly: true, platforms: ["windows", "android"]),
        .init(appID: 1_079_800, name: "Pistol Whip", vrOnly: true, platforms: ["windows", "android"]),
        .init(appID: 617_830, name: "SUPERHOT VR", vrOnly: true, platforms: ["windows", "android"]),
        .init(appID: 868_020, name: "Aperture Hand Lab", vrOnly: true, platforms: ["windows"]),
        .init(appID: 620_980, name: "Beat Saber", vrOnly: true, platforms: ["windows"]),
        .init(appID: 629_730, name: "Blade & Sorcery", vrOnly: true, platforms: ["windows"]),
        .init(appID: 1_592_190, name: "BONELAB", vrOnly: true, platforms: ["windows"]),
        .init(appID: 823_500, name: "BONEWORKS", vrOnly: true, platforms: ["windows"]),
        .init(appID: 658_920, name: "Half-Life 2: VR Mod", vrOnly: true, platforms: ["windows"]),
        .init(appID: 555_160, name: "Pavlov VR", vrOnly: true, platforms: ["windows"]),
        .init(appID: 916_840, name: "The Walking Dead: Saints & Sinners", vrOnly: true, platforms: ["windows"]),
    ]
}
