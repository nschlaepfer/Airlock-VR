import Foundation

// Synthetic event callbacks/clocks through the actual production C publisher
// and snapshot reader. No game/device, contact, reload-attempt or control claim.
@main enum ReloadDiagnosticsTests {
    typealias Diagnostics = KleptonReloadDiagnostics
    static var checks = 0, reads = 0, summaries = 0
    static var failures = [String]()
    static var emitted = [String]()
    static func check(_ value: Bool, _ label: String) {
        checks += 1
        if !value { failures.append(label) }
    }
    static func context(key: Int = -1, suppression: Int = -1,
                        invalid: Int = -1) -> Diagnostics.Context {
        .init(session: key == 0 ? 2 : 1, roomGeneration: key == 1 ? 2 : 1,
              inputRevision: key == 2 ? 2 : 1, worldOriginRevision: key == 3 ? 2 : 1,
              weaponHand: invalid == 0 ? 2 : (key == 4 ? 0 : 1),
              teleportEpoch: key == 5 ? 2 : 1, slideEpoch: key == 6 ? 2 : 1,
              poseReadyMask: invalid == 1 ? 4 : (suppression == 3 ? 1 : suppression == 4 ? 2 : suppression == 5 ? 0 : 3),
              inputBlocked: suppression == 0, positionalReady: suppression != 1,
              worldRecentering: suppression == 2, slideAvailable: suppression != 6,
              travelActive: suppression == 7)
    }
    static func signature(_ c: kl_hand_gameplay_context) -> [UInt64] {
        [UInt64(c.schema), UInt64(c.bytes), c.source, c.generation, c.sequence,
         c.heartbeat_time.bitPattern, c.heartbeat_age.bitPattern, c.read_time.bitPattern,
         UInt64(c.present_events), UInt64(bitPattern: Int64(c.grab_state)),
         c.magazine_inserted.sequence, c.magazine_inserted.time.bitPattern,
         c.round_chambered.sequence, c.round_chambered.time.bitPattern,
         c.chamber_empty.sequence, c.chamber_empty.time.bitPattern,
         c.grab_started.sequence, c.grab_started.time.bitPattern,
         c.grab_ended.sequence, c.grab_ended.time.bitPattern]
    }
    static func signature(_ c: kl_hand_gameplay_frame) -> [UInt64] {
        [c.source, c.generation, c.sequence, c.heartbeat_time.bitPattern,
         c.event_time.bitPattern, UInt64(bitPattern: Int64(c.event))]
    }
    static func read(_ time: Double) -> kl_hand_gameplay_context? {
        var result = kl_hand_gameplay_context()
        reads += 1
        return kl_hand_gameplay_context_read(time, &result) == 1 ? result : nil
    }
    struct Summary {
        let values: [String: [Int]]
        subscript(_ key: String) -> Int { values[key]![0] }
        func list(_ key: String) -> [Int] { values[key]! }
        init(_ line: String) {
            summaries += 1
            emitted.append(line)
            let keys = ["schema": 1, "window": 1, "samples": 1, "phases": 4,
                        "support": 3, "history": 3, "facts": 5, "cycles": 1,
                        "gates": 8, "resets": 1, "gap_ms": 1, "capped": 1]
            var parsed = [String: [Int]]()
            for field in line.split(separator: " ") {
                let parts = field.split(separator: "=", omittingEmptySubsequences: false)
                check(parts.count == 2, "summary field shape")
                guard parts.count == 2 else { continue }
                let key = String(parts[0]), numbers = parts[1].split(separator: ",").compactMap { Int($0) }
                check(parsed[key] == nil && keys[key] == numbers.count && numbers.allSatisfy { $0 >= 0 },
                      "fixed integer-only summary fields")
                parsed[key] = numbers
            }
            check(Set(parsed.keys) == Set(keys.keys), "no missing or raw-position fields")
            check(line.utf8.count < 512 && !line.lowercased().contains("nan") &&
                  !line.lowercased().contains("inf"), "bounded finite fixed summary")
            values = parsed
        }
    }
    struct Rig {
        var source: UInt64
        var diagnostic = Diagnostics()
        var time = 1.0
        var lines = [Summary]()
        var current = context()
        init() {
            reload_context_fixture_reset()
            source = kl_hand_gameplay_new_source()
            check(kl_hand_gameplay_publish(source, 0, time) == 1, "native activation")
            observe(time)
        }
        mutating func event(_ kind: Int32, _ at: Double, observe: Bool = true) {
            check(kl_hand_gameplay_publish(source, kind, at) == 1, "native callback accepted")
            if observe { self.observe(at) }
        }
        mutating func observe(_ at: Double, rawTime: Double? = nil) {
            time = at
            let sampleTime = rawTime ?? at
            let before = read(sampleTime)
            var legacyBefore = kl_hand_gameplay_frame()
            let legacyAvailable = kl_hand_gameplay_read(sampleTime, &legacyBefore)
            let line = diagnostic.observe(before, at: at, context: current)
            let after = read(sampleTime)
            var legacyAfter = kl_hand_gameplay_frame()
            check(kl_hand_gameplay_read(sampleTime, &legacyAfter) == legacyAvailable &&
                  signature(legacyBefore) == signature(legacyAfter), "legacy HUD unchanged by diagnostics")
            check(before.map(signature) == after.map(signature), "native context unchanged by diagnostics")
            if let line { lines.append(Summary(line)) }
        }
        mutating func finishWindow(at end: Double = 6.1) -> Summary {
            let count = lines.count
            while time < end {
                let next = min(end, time + 0.1)
                event(1, next)
            }
            check(lines.count > count, "window emits at bounded five-second cadence")
            return lines.last!
        }
        mutating func freshCycle(_ start: Double) {
            event(6, start); event(7, start + 0.01)
        }
    }

    static func distinctFacts() {
        var r = Rig()
        r.event(2, 1.01); r.event(6, 1.02); r.event(7, 1.03)
        for _ in 0..<10 { r.observe(1.03) }
        let s = r.finishWindow()
        check(s["cycles"] == 1 && s.list("facts") == [1, 0, 0, 1, 1],
              "one insertion/start/end counted exactly once across repeated reads")
        check(s["resets"] == 1 && s["capped"] == 0, "ordinary event sequence is not a context reset")
        let next = r.finishWindow(at: 11.2)
        check(next["cycles"] == 0 && next.list("facts") == [0, 0, 0, 0, 0],
              "window rotation preserves distinct-fact high water")
        var duplicates = Rig()
        duplicates.event(6, 1.01); duplicates.event(6, 1.02)
        duplicates.event(7, 1.03); duplicates.event(7, 1.04)
        let d = duplicates.finishWindow()
        check(d["cycles"] == 1 && d.list("facts")[3...4] == [2, 2],
              "new duplicate callbacks are facts but not multiple cycles")
        var gaps = Rig()
        for event: Int32 in [6, 7, 6, 7] { gaps.event(event, 1.01, observe: false) }
        gaps.observe(1.01)
        let g = gaps.finishWindow()
        check(g["cycles"] == 0 && g.list("history")[2] > 0, "coalesced history never counts attempts")
    }

    static func contextBoundaries() {
        for key in 0..<7 {
            var r = Rig(); r.event(2, 1.01); r.event(6, 1.02)
            r.current = context(key: key); r.event(7, 1.03)
            r.freshCycle(1.04)
            let summary = r.finishWindow()
            check(summary["cycles"] == 1 && summary["resets"] >= 2,
                  "context key \(key) cancels crossing interval and reacquires freshly")
        }
        for gate in 0..<8 {
            var r = Rig(); r.event(6, 1.01)
            r.current = context(suppression: gate); r.event(7, 1.02)
            r.current = context(); r.observe(1.03)
            r.freshCycle(1.04)
            let summary = r.finishWindow()
            let index = gate < 3 ? 0 : gate < 6 ? 1 : gate == 6 ? 2 : 3
            check(summary["cycles"] == 1 && summary.list("gates")[index] > 0,
                  "suspension \(gate) cancels crossing interval then fresh baseline")
        }
        for invalid in 0..<2 {
            var r = Rig(); r.event(6, 1.01)
            r.current = context(invalid: invalid); r.observe(1.02)
            r.current = context(); r.event(7, 1.03); r.freshCycle(1.04)
            check(r.finishWindow(at: 6.2)["cycles"] == 1, "invalid context cannot carry a pending cycle")
        }
    }

    static func nativeBoundaries() {
        for fault in 0..<4 {
            var r = Rig(); r.event(6, 1.01)
            switch fault {
            case 0: r.event(5, 1.02)
            case 1:
                r.observe(1.5) // Actual350ms lease expiry returns unavailable.
                r.event(1, 1.51)
            case 2:
                r.source = kl_hand_gameplay_new_source(); r.event(0, 1.02)
            default:
                check(kl_hand_gameplay_publish(r.source, 6, 1) == 0, "native backwards callback refused")
                r.observe(1.02)
            }
            let t = r.time + 0.01
            r.event(7, t); r.freshCycle(t + 0.01)
            check(r.finishWindow()["cycles"] == 1, "native invalidation \(fault) cannot bridge old cycle")
        }
    }

    static func futureAndClock() {
        var future = Rig()
        future.event(6, 1.02, observe: false); future.observe(1.01)
        future.event(7, 1.02, observe: false); future.observe(1.01)
        for _ in 0..<5 { future.observe(1.01) }
        future.observe(1.02); future.observe(1.02)
        let f = future.finishWindow()
        check(f["cycles"] == 1 && f.list("facts") == [0, 0, 0, 1, 1] && f.list("gates")[5] > 0,
              "future facts become current once, with one deferred complete interval")
        var mismatch = Rig(); mismatch.event(6, 1.01)
        mismatch.observe(1.03, rawTime: 1.02)
        mismatch.event(7, 1.04); mismatch.freshCycle(1.05)
        let m = mismatch.finishWindow()
        check(m["cycles"] == 1 && m.list("gates")[7] == 1 && m.list("gates")[4] >= 1,
              "mismatched caller/read clock retires pending evidence")
        var suspended = Rig(); suspended.event(6, 1.01); suspended.diagnostic.suspend()
        suspended.event(7, 1.02); suspended.freshCycle(1.03)
        check(suspended.finishWindow(at: 6.2)["cycles"] == 1, "explicit suspend resets pending evidence")
        var backwards = Rig(); backwards.event(6, 1.02); backwards.observe(1.01)
        backwards.event(7, 1.03); backwards.freshCycle(1.04)
        check(backwards.finishWindow(at: 6.2)["cycles"] == 1, "backward read cannot bridge pending evidence")
        for invalidTime in [Double.nan, .infinity, -1] {
            var r = Rig(); r.event(6, 1.01)
            check(r.diagnostic.observe(read(1.01), at: invalidTime, context: r.current) == nil,
                  "invalid diagnostic clock gives no invalid numeric output")
            r.event(7, 1.02); r.freshCycle(1.03)
            check(r.finishWindow(at: 6.2)["cycles"] == 1, "invalid clock resets crossing interval")
        }
    }

    static func ageAndCaps() {
        var aged = Rig(); aged.event(2, 1.01)
        while aged.time < 36.2 { aged.event(1, min(36.2, aged.time + 0.1)) }
        check(aged.lines.reduce(0) { $0 + $1.list("facts")[0] } == 1,
              "heartbeats and window rotations do not refresh insertion age or fact identity")
        check(aged.lines.last!.list("gates")[6] > 0 && aged.lines.last!.list("phases")[0] > 0,
              "thirty-second retained event expires despite live native heartbeat")
        var windows = Rig()
        check(windows.diagnostic.hasCapacity, "new diagnostic permits bounded native reads")
        for number in 1...514 { windows.event(1, 1 + Double(number) * 5) }
        check(windows.lines.count == 512 && windows.lines.first!["window"] == 1 &&
              windows.lines.last!["window"] == 512, "hard512 summary cap")
        check(!windows.diagnostic.hasCapacity, "exhausted diagnostic disables further native reads")
        windows.diagnostic.suspend(); windows.event(1, 3000)
        check(windows.lines.count == 512 && !windows.diagnostic.hasCapacity,
              "suspend does not reopen exhausted output budget")
        // Exercise the formerly early-returning sample cap: repeated *actual*
        // empty C snapshots reach it cheaply, then a later clock must emit.
        reload_context_fixture_reset(); let source = kl_hand_gameplay_new_source()
        check(kl_hand_gameplay_publish(source, 0, 1) == 1, "sample-cap source")
        var capped = Diagnostics()
        var premature = false
        for _ in 0..<1_000_002 {
            premature = capped.observe(read(1), at: 1, context: context()) != nil || premature
        }
        check(!premature, "sample cap cannot emit before five seconds")
        check(kl_hand_gameplay_publish(source, 1, 6) == 1, "cap later heartbeat")
        let line = capped.observe(read(6), at: 6, context: context())
        check(line != nil, "sample cap still permits time-based emission")
        if let line {
            let s = Summary(line)
            check(s["samples"] == 1_000_000 && s["capped"] == 1, "sample cap accurately reported")
        }
        var huge = Diagnostics(); _ = huge.observe(read(6), at: 6, context: context())
        let large = huge.observe(read(Double.greatestFiniteMagnitude), at: .greatestFiniteMagnitude, context: context())
        check(large != nil, "large finite time emits without integer overflow")
        if let large { check(Summary(large)["gap_ms"] == 10_000, "gap is bounded before integer conversion") }
    }

    static func main() {
        distinctFacts(); contextBoundaries(); nativeBoundaries(); futureAndClock(); ageAndCaps()
        if !failures.isEmpty {
            print("FAILED \(failures.count) / \(checks): \(failures)")
            exit(1)
        }
        if CommandLine.arguments.count > 1 {
            try! (emitted.joined(separator: "\n") + "\n").write(
                toFile: CommandLine.arguments[1], atomically: true, encoding: .utf8)
        }
        print("\(checks) checks; \(reads) production C reads; \(summaries) parsed bounded summaries. Read-only host diagnostics, no device/control evidence.")
    }
}
