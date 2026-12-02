import Foundation

/// A VR game on the player's Steam account: what Airlock's library shows for it.
public struct LibraryGame: Sendable, Hashable, Codable, Identifiable {
    public var id: UInt32 { appID }
    public let appID: UInt32
    public let name: String
    /// VR only (no flat mode). Otherwise VR is optional.
    public let vrOnly: Bool
    /// Steam's platforms for the app (`common/oslist`): "windows", "linux", "macos".
    public let platforms: [String]

    public init(appID: UInt32, name: String, vrOnly: Bool, platforms: [String]) {
        self.appID = appID; self.name = name; self.vrOnly = vrOnly; self.platforms = platforms
    }

    /// A Linux build is where an ARM64 build lives (Valve ships Alyx's inside its Linux depot, for the
    /// Steam Frame), so it's the only kind of game that can run natively on the headset.
    public var hasLinuxBuild: Bool { platforms.contains("linux") }

    /// Steam's library art: the tall capsule, the wide hero and the store header.
    public var capsuleURL: URL { Self.art(appID, "library_600x900.jpg") }
    public var heroURL: URL { Self.art(appID, "library_hero.jpg") }
    public var headerURL: URL { Self.art(appID, "header.jpg") }

    static func art(_ appID: UInt32, _ file: String) -> URL {
        URL(string: "https://cdn.cloudflare.steamstatic.com/steam/apps/\(appID)/\(file)")!
    }

    /// Reads one app's product info. Nil unless it is a game with SteamVR support.
    static func parse(appID: UInt32, appinfo root: KV) -> LibraryGame? {
        guard let common = root["common"],
              common["type"]?.string?.lowercased() == "game" else { return nil }
        let onlyVR = common["onlyvrsupport"]?.string == "1"
        let vr = onlyVR || common["openvrsupport"]?.string == "1"
            || common["playareavr"] != nil || common["controllervr"] != nil
        guard vr else { return nil }
        let platforms = (common["oslist"]?.string ?? "")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        return LibraryGame(appID: appID, name: common["name"]?.string ?? "App \(appID)", vrOnly: onlyVR, platforms: platforms)
    }
}

public extension SteamApps {
    /// Every app id the account's licenses grant.
    func ownedAppIDs(licenses: [License]) async throws -> [UInt32] {
        var tokens: [UInt32: UInt64] = [:]
        for l in licenses where l.accessToken != 0 { tokens[l.packageID] = l.accessToken }
        let ids = licenses.map(\.packageID)
        var apps = Set<UInt32>()
        for batch in stride(from: 0, to: ids.count, by: 400).map({ Array(ids[$0..<min($0 + 400, ids.count)]) }) {
            let r = try await productInfo(packages: batch.map { ($0, tokens[$0] ?? 0) })
            for p in r.packages where p.buffer.count > 4 {
                let kv = try KV.parseBinary(p.buffer.dropFirst(4))
                let pkg = kv.children.first?.1 ?? kv
                for (_, a) in pkg["appids"]?.children ?? [] { if let v = a.int { apps.insert(UInt32(v)) } }
            }
        }
        return apps.sorted()
    }

    /// The VR games among `appIDs`, by name. Asked in batches; an app Steam won't describe is skipped.
    func vrGames(_ appIDs: [UInt32]) async throws -> [LibraryGame] {
        var games: [LibraryGame] = []
        for batch in stride(from: 0, to: appIDs.count, by: 250).map({ Array(appIDs[$0..<min($0 + 250, appIDs.count)]) }) {
            let tokens = (try? await accessTokens(apps: batch).apps) ?? [:]
            let r = try await productInfo(apps: batch.map { ($0, tokens[$0] ?? 0) })
            for item in r.apps {
                guard let kv = try? KV.parseText(item.buffer) else { continue }
                if let game = LibraryGame.parse(appID: item.id, appinfo: kv["appinfo"] ?? kv) { games.append(game) }
            }
        }
        return games.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

public extension SteamLauncher {
    /// The VR games on the signed-in account.
    func vrLibrary() async throws -> [LibraryGame] {
        let apps = SteamApps(cm: cm)
        let ids = try await apps.ownedAppIDs(licenses: try await cm.licenses())
        return try await apps.vrGames(ids)
    }
}
