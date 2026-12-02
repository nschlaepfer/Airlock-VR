import SwiftUI
import SteamLauncherKit

/// Where a game stands with Airlock. Airlock runs native ARM builds on the headset, so what Steam
/// ships decides it: a game with an Airlock package plays; one with an Android (ARM64) or Linux build
/// could get one; a Windows-only game can't, yet.
enum Compatibility: Equatable {
    case ready
    case candidate(String)
    case notYet

    init(_ game: LibraryGame) {
        if game.appID == GameProfile.halfLifeAlyx.appID { self = .ready }
        else if game.platforms.contains("android") { self = .candidate("Android ARM64 build") }
        else if game.hasLinuxBuild { self = .candidate("Linux build") }
        else { self = .notYet }
    }

    var label: String {
        switch self {
        case .ready: return "Ready"
        case .candidate: return "Candidate"
        case .notYet: return "Not yet"
        }
    }

    var symbol: String {
        switch self {
        case .ready: return "checkmark.seal.fill"
        case .candidate: return "cpu"
        case .notYet: return "xmark.octagon"
        }
    }

    var color: Color {
        switch self {
        case .ready: return Brand.hull
        case .candidate: return Brand.warm
        case .notYet: return Brand.steel
        }
    }

    var rank: Int {
        switch self {
        case .ready: return 0
        case .candidate: return 1
        case .notYet: return 2
        }
    }
}

/// Airlock's window once signed in: a tab bar on its leading edge (Library, Input, Settings), and a
/// status strip under the window with the controllers, the input and the space left.
struct AirlockShell: View {
    @EnvironmentObject var model: LauncherModel
    var onPlay: () -> Void
    @State private var tab = DemoState.current?.tab ?? .library

    enum Tab: Hashable { case library, input, settings }

    var body: some View {
        TabView(selection: $tab) {
            LibraryTab(onPlay: onPlay)
                .tabItem { Label("Library", systemImage: "square.grid.2x2.fill") }
                .tag(Tab.library)
            InputTab()
                .tabItem { Label("Input", systemImage: "gamecontroller.fill") }
                .tag(Tab.input)
            SettingsTab()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(Tab.settings)
        }
        .ornament(attachmentAnchor: .scene(.bottom), contentAlignment: .top) {
            StatusStrip(openInput: { tab = .input }).padding(.top, 16)
        }
    }
}

// MARK: Library

struct LibraryTab: View {
    @EnvironmentObject var model: LauncherModel
    var onPlay: () -> Void
    @State private var filter = Filter.all

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", ready = "Ready", candidates = "Candidates", notYet = "Not yet"
        var id: String { rawValue }

        func admits(_ c: Compatibility) -> Bool {
            switch (self, c) {
            case (.all, _), (.ready, .ready), (.candidates, .candidate), (.notYet, .notYet): return true
            default: return false
            }
        }
    }

    /// The account's VR games, ready ones first. The packaged game is always on the shelf, even before
    /// the first scan finishes.
    private var games: [LibraryGame] {
        var all = model.library
        let packaged = GameProfile.halfLifeAlyx
        if !all.contains(where: { $0.appID == packaged.appID }) {
            all.append(LibraryGame(appID: packaged.appID, name: packaged.title, vrOnly: true, platforms: ["windows", "linux"]))
        }
        return all.sorted {
            let a = Compatibility($0).rank, b = Compatibility($1).rank
            return a != b ? a < b : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private var selected: LibraryGame? { games.first { $0.appID == model.selectedApp } ?? games.first }

    var body: some View {
        let all = games
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if let selected { FeaturedBand(game: selected, onPlay: onPlay) }

                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .center, spacing: 14) {
                        HazardStripes()
                        Text("Your VR games").font(.title.weight(.bold))
                        Spacer(minLength: 0)
                        ScanButton()
                    }
                    HStack(spacing: 18) {
                        Picker("Show", selection: $filter) {
                            ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .fixedSize()
                        Text(summary(all)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding(.horizontal, 36)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 168), spacing: 20, alignment: .top)],
                          alignment: .leading, spacing: 26) {
                    ForEach(all.filter { filter.admits(Compatibility($0)) }) { game in
                        CapsuleCard(game: game, selected: game.appID == selected?.appID) {
                            withAnimation(.spring(duration: 0.45)) { model.selectedApp = game.appID }
                        }
                    }
                }
                .padding(.horizontal, 36)
            }
            .padding(.bottom, 44)
        }
        .scrollIndicators(.hidden)
        .background(Brand.deep.opacity(0.55))
    }

    private func summary(_ all: [LibraryGame]) -> String {
        let ready = all.filter { Compatibility($0) == .ready }.count
        let candidates = all.filter { if case .candidate = Compatibility($0) { return true } else { return false } }.count
        return "\(all.count) on Steam · \(ready) ready · \(candidates) candidate\(candidates == 1 ? "" : "s")"
    }
}

/// The library's refresh, and how the last scan went.
private struct ScanButton: View {
    @EnvironmentObject var model: LauncherModel

    var body: some View {
        switch model.libraryScan {
        case .scanning:
            ProgressView().controlSize(.small).frame(width: 44, height: 44)
        case .failed(let why):
            Button { model.scanLibrary() } label: { Image(systemName: "exclamationmark.arrow.circlepath") }
                .help("Couldn't read your library: \(why). Try again.")
                .tint(Brand.warm)
        default:
            Button { model.scanLibrary() } label: { Image(systemName: "arrow.clockwise") }
                .help("Read your Steam library again")
        }
    }
}

/// The selected game, big: its wide art, where it stands with Airlock, and what to do next.
private struct FeaturedBand: View {
    @EnvironmentObject var model: LauncherModel
    let game: LibraryGame
    var onPlay: () -> Void

    private var compat: Compatibility { Compatibility(game) }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            BandArt(game: game)
                .overlay(LinearGradient(stops: [.init(color: .black.opacity(0.25), location: 0),
                                                .init(color: .clear, location: 0.3),
                                                .init(color: Brand.deep.opacity(0.92), location: 1)],
                                        startPoint: .top, endPoint: .bottom))
                .overlay(LinearGradient(colors: [Brand.deep.opacity(0.7), .clear], startPoint: .leading, endPoint: .center))

            VStack(alignment: .leading, spacing: 14) {
                CompatPill(compat: compat)
                Text(game.name)
                    .font(.system(size: 52, weight: .heavy))
                    .tracking(-1.2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .shadow(color: .black.opacity(0.5), radius: 18)
                Text(meta).font(.title3).foregroundStyle(.secondary)
                next.padding(.top, 6)
            }
            .padding(36)
            .frame(maxWidth: 860, alignment: .leading)
            .id(game.appID)
            .transition(.opacity.combined(with: .offset(y: 12)))
        }
        .frame(height: 380)
        .clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
        .overlay(alignment: .topLeading) { AirlockChip().padding(22) }
        .padding(.horizontal, 20)
        .padding(.top, 20)
    }

    private var meta: String {
        let platforms = game.platforms.map { p -> String in
            switch p {
            case "windows": return "Windows"
            case "linux": return "Linux"
            case "android": return "Android"
            case "macos": return "Mac"
            default: return p.capitalized
            }
        }
        return ([game.vrOnly ? "VR only" : "VR optional"] + (platforms.isEmpty ? [] : ["On Steam for " + platforms.joined(separator: ", ")]))
            .joined(separator: " · ")
    }

    @ViewBuilder private var next: some View {
        switch compat {
        case .ready:
            if model.ownsPackagedGame { PlayControls(onPlay: onPlay) }
            else { Note(symbol: "cart", text: "Not on this Steam account. Add it to your library on Steam, then refresh.") }
        case .candidate(let build):
            Note(symbol: "cpu",
                 text: "Steam ships an \(build) of this game, the kind Airlock's engine runs natively. It needs an Airlock package before it can play.")
        case .notYet:
            Note(symbol: "pc", text: "Windows only on Steam. Airlock runs native ARM builds on the headset, and this game doesn't ship one yet.")
        }
    }
}

/// Steam's wide library art, else the store header, else a dark wash.
private struct BandArt: View {
    let game: LibraryGame

    var body: some View {
        AsyncImage(url: game.heroURL, transaction: Transaction(animation: .easeOut(duration: 0.5))) { phase in
            if case .success(let image) = phase {
                image.resizable().scaledToFill()
            } else {
                AsyncImage(url: game.headerURL) { p in
                    if case .success(let image) = p { image.resizable().scaledToFill().blur(radius: 2) }
                    else { LinearGradient(colors: [Color(red: 0.2, green: 0.22, blue: 0.24), Brand.deep], startPoint: .topTrailing, endPoint: .bottomLeading) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}

private struct Note: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.secondary).frame(width: 28)
            Text(text).font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 640, alignment: .leading)
        .padding(18)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct CompatPill: View {
    let compat: Compatibility

    var body: some View {
        Label(compat.label, systemImage: compat.symbol)
            .font(.callout.weight(.bold))
            .foregroundStyle(compat == .ready ? Brand.deep : compat.color)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(compat == .ready ? AnyShapeStyle(Brand.hull) : AnyShapeStyle(compat.color.opacity(0.16)), in: .capsule)
    }
}

/// One game on the shelf: its tall Steam capsule, lit when selected; dimmed when it can't play.
private struct CapsuleCard: View {
    let game: LibraryGame
    let selected: Bool
    let select: () -> Void

    var body: some View {
        let compat = Compatibility(game)
        Button(action: select) {
            VStack(alignment: .leading, spacing: 10) {
                AsyncImage(url: game.capsuleURL, transaction: Transaction(animation: .easeOut(duration: 0.4))) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        ZStack {
                            LinearGradient(colors: [Color(red: 0.22, green: 0.24, blue: 0.26), Brand.deep], startPoint: .top, endPoint: .bottom)
                            Text(game.name).font(.headline).multilineTextAlignment(.center).padding(12)
                        }
                    }
                }
                .frame(width: 150, height: 225)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .saturation(compat == .notYet ? 0.25 : 1)
                .opacity(compat == .notYet ? 0.7 : 1)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: compat.symbol)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(compat == .ready ? Brand.accent : compat.color)
                        .frame(width: 28, height: 28)
                        .background(compat == .ready ? AnyShapeStyle(Brand.hull) : AnyShapeStyle(.ultraThinMaterial), in: .circle)
                        .padding(8)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(selected ? Brand.accent : .clear, lineWidth: 3)
                }
                .shadow(color: selected ? Brand.accent.opacity(0.4) : .clear, radius: 16)
                VStack(alignment: .leading, spacing: 3) {
                    Text(game.name).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(compat.label).font(.caption.weight(.semibold)).foregroundStyle(compat.color)
                }
                .frame(width: 150, alignment: .leading)
            }
            .contentShape(.hoverEffect, .rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
        .accessibilityLabel("\(game.name), \(compat.label)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: Input

struct InputTab: View {
    @EnvironmentObject var model: LauncherModel
    @State private var guide: Guide? = DemoState.current == .controlsheet ? .controllers : nil

    enum Guide: String, Identifiable { case controllers, hands; var id: String { rawValue } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                HStack(alignment: .center, spacing: 26) {
                    SenseControllers(state: model.controllers, waiting: model.inputChoice != .hands, size: 1.6)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 14) {
                            HazardStripes()
                            Text("Input").font(.largeTitle.weight(.bold))
                        }
                        Text("Sense controllers or your bare hands. Airlock picks at Play, so turning the controllers on is all it takes.")
                            .font(.title3).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                InputPanel()
                HStack(spacing: 14) {
                    Button { guide = .controllers } label: { Label("Controller layout", systemImage: "gamecontroller") }
                    if AirlockInput.handsAvailable {
                        Button { guide = .hands } label: { Label("Hand gestures", systemImage: "hand.raised") }
                    }
                }
                .buttonStyle(.bordered)
            }
            .padding(40)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .background(Brand.deep.opacity(0.55))
        .sheet(item: $guide) { which in
            if which == .controllers { ControllerControlsSheet() } else { HandControlsSheet() }
        }
    }
}

// MARK: Settings

struct SettingsTab: View {
    @EnvironmentObject var model: LauncherModel
    @State private var showLicenses = false
    @State private var showDiagnostics = false
    /// Read by the game app's Lifecycle (KleptonApp.swift) when the app is left mid-game.
    @AppStorage("airlock.keepGameOnLeave") private var keepGameOnLeave = true
    @AppStorage(GraphicsPreset.preferenceKey) private var graphics = GraphicsPreset.balanced.rawValue

    var body: some View {
        NavigationStack {
            Form {
                Section("Steam") {
                    LabeledContent("Signed in as", value: model.accountName)
                    LabeledContent("VR games found", value: "\(model.library.count)")
                    Button("Read my library again") { model.scanLibrary() }
                    Button("Sign out", role: .destructive) { model.signOut() }
                }
                Section {
                    Picker("Graphics", selection: $graphics) {
                        ForEach(GraphicsPreset.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Graphics")
                } footer: {
                    Text((GraphicsPreset(rawValue: graphics) ?? .balanced).blurb + " Applies at the next Play.")
                }
                Section {
                    Toggle("Keep the game when you leave", isOn: $keepGameOnLeave)
                } header: {
                    Text("Experimental")
                } footer: {
                    Text("Pressing the Digital Crown mid-game pauses the game instead of closing it, and Airlock offers Resume when you come back. If visionOS needs the memory meanwhile, the game closes and the next Play starts fresh.")
                }
                Section("This headset") {
                    if let free = model.freeSpace { LabeledContent("Free space", value: free.bytes) }
                    LabeledContent("Half-Life: Alyx download", value: model.downloadBytes > 0 ? model.downloadBytes.bytes : "—")
                }
                Section("About") {
                    LabeledContent("Airlock", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
                    Text("Runs native ARM builds of your own Steam games on Vision Pro. Built on Klepton by Max Thomas, and started from Glovebox; both MIT licensed.")
                        .foregroundStyle(.secondary)
                    Button("Licenses") { showLicenses = true }
                }
                Section {
                    Button("Share Diagnostics") { showDiagnostics = true }
                } footer: {
                    Text("Zips this headset's game and app logs and opens the share sheet, so you can AirDrop or mail them. Airlock sends nothing by itself; your Steam sign-in and saves never go in.")
                }
            }
            .navigationTitle("Settings")
            .scrollContentBackground(.hidden)
            .background(Brand.deep.opacity(0.55))
        }
        .sheet(isPresented: $showLicenses) { LicensesSheet() }
        .sheet(isPresented: $showDiagnostics) { DiagnosticsSheet() }
        .task {
            // The design-review screen with the sheet open (DemoState).
            guard DemoState.current == .diagnostics else { return }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            showDiagnostics = true
        }
    }
}

// MARK: Status strip

/// Under the window: both controllers and their batteries, what Play will start with, and the space left.
private struct StatusStrip: View {
    @EnvironmentObject var model: LauncherModel
    var openInput: () -> Void

    var body: some View {
        HStack(spacing: 18) {
            HStack(spacing: 10) {
                SenseControllers(state: model.controllers, waiting: false, size: 0.42)
                Text(padsText).font(.callout.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
            }
            Divider().frame(height: 26)
            Button(action: openInput) {
                Label(inputText, systemImage: model.inputMode.symbol).font(.callout.weight(.semibold)).fixedSize()
            }
            .buttonStyle(.plain)
            .foregroundStyle(Brand.hull)
            if let free = model.freeSpace {
                Divider().frame(height: 26)
                Label("\(free.bytes) free", systemImage: "internaldrive").font(.callout).foregroundStyle(.secondary).fixedSize()
            }
            if let saves = savesText {
                Divider().frame(height: 26)
                Label(saves.text, systemImage: saves.symbol).font(.callout).foregroundStyle(.secondary).fixedSize()
            }
            if model.libraryScan == .scanning {
                Divider().frame(height: 26)
                HStack(spacing: 8) { ProgressView().controlSize(.mini); Text("Reading library").font(.callout) }
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        .glassBackgroundEffect(in: .capsule)
    }

    private var padsText: String {
        func level(_ pad: ControllerState.Pad?) -> String {
            guard let pad else { return "off" }
            return pad.battery.map { "\(Int(($0 * 100).rounded()))%" } ?? "on"
        }
        if model.controllers.connected == 0 { return "Controllers off" }
        return "L \(level(model.controllers.left)) · R \(level(model.controllers.right))"
    }

    private var savesText: (text: String, symbol: String)? {
        switch model.saves {
        case .syncing: return ("Syncing saves", "arrow.triangle.2.circlepath.icloud")
        case .failed: return ("Steam Cloud offline", "exclamationmark.icloud")
        case .synced: return ("Saves synced", "checkmark.icloud")
        case nil: return nil
        }
    }

    private var inputText: String {
        guard AirlockInput.handsAvailable else { return "Controllers" }
        return model.inputChoice == .auto ? "Auto · \(model.inputMode.title)" : model.inputChoice.title
    }
}
