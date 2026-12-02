import Foundation

// Compile against the real configuration/trace/recognizer types, deliberately
// without KleptonPewTraceCapture. Reading provenance must not depend on or arm
// the recorder. No recorder instance, filesystem write or preferences mutation
// is performed by this test. Hashes below are metadata fixtures, not evidence
// that this executable came from a physical headset build.
@main enum PewTraceConfigurationTests {
    static var checks = 0
    static var failures = 0
    static let source = String(repeating: "0123456789abcdef", count: 4)
    static let settings = String(repeating: "fedcba9876543210", count: 4)
    static var validInfo: [String: Any] {
        ["CFBundleVersion": "75", "KleptonPewTraceSourceSHA256": source,
         "KleptonPewTraceEnabledSettingsSHA256": settings,
         "KleptonPewTraceCompiler": "Swift configuration fixture"]
    }
    static func check(_ ok: Bool, _ reason: String) {
        checks += 1
        if !ok { failures += 1; if failures < 24 { print("FAIL: \(reason)") } }
    }
    static func accept(_ info: [String: Any], build: String = "75", compiler: String = "Swift configuration fixture") {
        do {
            let identity = try KleptonPewTraceConfiguration.identity(pewEnabled: true, info: info)
            check(identity.valid, "configuration must return an identity accepted by the trace contract")
            check(identity.sourceSHA256 == source, "source digest is preserved exactly")
            check(identity.settingsSHA256 == settings, "enabled-settings digest is preserved exactly")
            check(identity.build == build, "build identity is preserved exactly")
            check(identity.compiler == compiler, "compiler provenance is preserved or explicitly unspecified")
            check(identity.platform == ProcessInfo.processInfo.operatingSystemVersionString,
                  "platform comes from the current process")
            let again = try KleptonPewTraceConfiguration.identity(pewEnabled: true, info: info)
            check(again == identity, "reading provenance is repeatable without consuming state")
        } catch { check(false, "valid metadata refused: \(error)") }
    }
    static func refuse(_ info: [String: Any], reason: String, enabled: Bool = true) {
        do {
            let identity = try KleptonPewTraceConfiguration.identity(pewEnabled: enabled, info: info)
            check(false, "\(reason) was accepted; resulting identity.valid=\(identity.valid)")
        } catch let error as KleptonPewTraceConfiguration.ConfigurationError {
            switch error {
            case .disabled: check(!enabled, "only an explicitly disabled recognizer reports disabled")
            case .unavailable: check(enabled, "disabled must be refused before inspecting metadata")
            }
        } catch { check(false, "\(reason) produced an unexpected error type") }
    }
    static func main() {
        let original = validInfo
        accept(original)
        check(NSDictionary(dictionary: original).isEqual(to: validInfo), "input dictionary is unchanged")
        refuse(original, reason: "disabled recognizer", enabled: false)
        refuse([:], reason: "disabled with absent metadata", enabled: false)
        refuse(["CFBundleVersion": 75], reason: "disabled with malformed metadata", enabled: false)
        refuse([:], reason: "missing build and digests")

        for key in ["KleptonPewTraceSourceSHA256", "KleptonPewTraceEnabledSettingsSHA256"] {
            var missing = validInfo; missing.removeValue(forKey: key)
            refuse(missing, reason: "missing \(key)")
            let badDigests: [Any] = [NSNull(), 75, true, [source], "", String(repeating: "a", count: 63),
                String(repeating: "a", count: 65), String(repeating: "A", count: 64),
                String(repeating: "g", count: 64), String(repeating: "a", count: 63) + " ",
                String(repeating: "a", count: 63) + "\n", String(repeating: "a", count: 63) + "\0",
                String(repeating: "a", count: 63) + "é", "0x" + String(repeating: "a", count: 62)]
            for bad in badDigests {
                var info = validInfo; info[key] = bad
                refuse(info, reason: "malformed \(key)")
            }
        }
        var missingBuild = validInfo; missingBuild.removeValue(forKey: "CFBundleVersion")
        refuse(missingBuild, reason: "missing build")
        let badBuilds: [Any] = [NSNull(), 75, true, ["75"], "", String(repeating: "7", count: 129),
                               String(repeating: "é", count: 65)]
        for bad in badBuilds {
            var info = validInfo; info["CFBundleVersion"] = bad
            refuse(info, reason: "missing, malformed or oversized build")
        }
        // Identity stores build provenance as a bounded opaque string; this
        // reader does not add a different numeric-version parser.
        var edge = validInfo; edge["CFBundleVersion"] = String(repeating: "7", count: 128)
        accept(edge, build: String(repeating: "7", count: 128))
        edge["CFBundleVersion"] = String(repeating: "é", count: 64)
        accept(edge, build: String(repeating: "é", count: 64))
        edge["CFBundleVersion"] = "75.local"
        accept(edge, build: "75.local")

        var compiler = validInfo; compiler.removeValue(forKey: "KleptonPewTraceCompiler")
        accept(compiler, compiler: "unspecified")
        compiler["KleptonPewTraceCompiler"] = 75
        accept(compiler, compiler: "unspecified")
        compiler["KleptonPewTraceCompiler"] = String(repeating: "s", count: 512)
        accept(compiler, compiler: String(repeating: "s", count: 512))
        compiler["KleptonPewTraceCompiler"] = String(repeating: "s", count: 513)
        refuse(compiler, reason: "oversized compiler provenance")
        compiler["KleptonPewTraceCompiler"] = String(repeating: "é", count: 257)
        refuse(compiler, reason: "compiler provenance exceeds UTF-8 byte limit")

        // Validate the shared contract independently of the configuration
        // parser, so returned metadata cannot be silently unusable by capture.
        let identity = KleptonPewTrace.Identity(sourceSHA256: source, settingsSHA256: settings, build: "75")
        check(identity.valid, "fixture identity satisfies trace contract")
        var oversized = identity; oversized.build = String(repeating: "7", count: 129)
        check(!oversized.valid, "trace rejects build beyond128 bytes")
        oversized = identity; oversized.compiler = String(repeating: "s", count: 513)
        check(!oversized.valid, "trace rejects compiler beyond512 bytes")
        var other = identity; other.sourceSHA256 = settings
        check(!identity.matchesRecognizer(other), "different source is a different recognizer identity")
        other = identity; other.settingsSHA256 = source
        check(!identity.matchesRecognizer(other), "different settings are a different recognizer identity")
        other = identity; other.build = "host replay"; other.platform = "host"
        check(identity.matchesRecognizer(other), "recorded platform/build can differ for intended host replay")
        print("\(checks) Pew trace configuration checks; \(failures) failures. Recorder not linked or armed.")
        if failures > 0 { exit(1) }
    }
}
