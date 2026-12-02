import Foundation

// Read-only, bounded summaries. These count renderer reads, newly observed
// retained facts and complete support-grab callback intervals, never attempts,
// failed reloads, slide contact, weapon ownership or permission for an action.
struct KleptonReloadDiagnostics {
    struct Context: Equatable {
        let session, roomGeneration, inputRevision, worldOriginRevision: UInt64
        let weaponHand: Int
        let teleportEpoch, slideEpoch: UInt64
        let poseReadyMask: UInt8
        let inputBlocked, positionalReady, worldRecentering: Bool
        let slideAvailable, travelActive: Bool
        fileprivate var key: Key {
            Key(session: session, roomGeneration: roomGeneration,
                inputRevision: inputRevision, worldOriginRevision: worldOriginRevision,
                weaponHand: weaponHand, teleportEpoch: teleportEpoch, slideEpoch: slideEpoch)
        }
        fileprivate var suspended: Bool {
            inputBlocked || !positionalReady || worldRecentering || poseReadyMask != 3 ||
                !slideAvailable || travelActive
        }
    }
    fileprivate struct Key: Equatable {
        let session, roomGeneration, inputRevision, worldOriginRevision: UInt64
        let weaponHand: Int
        let teleportEpoch, slideEpoch: UInt64
    }
    // Matches the existing read-only pistol insertion observation window.
    // This age is for diagnostics only and never grants reload assistance.
    private var consumer = KleptonReloadContext(policy: .init(maximumEventAge: 30)!)
    private var contextKey: Key?
    private var wasSuspended = false
    private var owner: KleptonReloadContext.Owner?
    private var factsSeen = [UInt64](repeating: 0, count: 5)
    private var began: Double?, last: Double?
    private var window: UInt64 = 0
    private var samples = 0, cycles = 0, resets = 0, gapMs = 0
    private var phases = [Int](repeating: 0, count: 4)
    private var support = [Int](repeating: 0, count: 3)
    private var history = [Int](repeating: 0, count: 3)
    private var facts = [Int](repeating: 0, count: 5)
    // blocked/position/recenter, missing pose, action unavailable, travel,
    // native unavailable, future fact, expired fact, mismatched read clock.
    private var gates = [Int](repeating: 0, count: 8)
    private var capped = false
    private static let sampleLimit = 1_000_000
    private static let windowLimit: UInt64 = 512
    var hasCapacity: Bool { window < Self.windowLimit }

    private mutating func clearWindow(at time: Double?) {
        began = time; last = time; samples = 0; cycles = 0; resets = 0; gapMs = 0; capped = false
        for i in phases.indices { phases[i] = 0 }
        for i in support.indices { support[i] = 0 }
        for i in history.indices { history[i] = 0 }
        for i in facts.indices { facts[i] = 0 }
        for i in gates.indices { gates[i] = 0 }
    }

    mutating func suspend() {
        consumer.reset(); contextKey = nil; owner = nil; wasSuspended = true
        for i in factsSeen.indices { factsSeen[i] = 0 }
        clearWindow(at: nil)
    }

    // Call once, after existing final input/HUD publications. `now` is the same
    // eventTime used for the legacy HUD read; no clocks/providers are sampled.
    mutating func observe(_ raw: kl_hand_gameplay_context?, at now: Double,
                          context: Context) -> String? {
        guard hasCapacity else { return nil }
        guard now.isFinite, now >= 0, (0...1).contains(context.weaponHand),
              context.poseReadyMask & ~UInt8(3) == 0 else { suspend(); return nil }
        if last.map({ now < $0 }) == true { suspend() }
        if began == nil { clearWindow(at: now) }
        let gap = last.map { now - $0 } ?? 0; last = now
        gapMs = max(gapMs, Int(min(10_000, max(0, gap * 1000))))
        let changed = contextKey != context.key || wasSuspended != context.suspended
        if changed || context.suspended { consumer.reset() }
        contextKey = context.key; wasSuspended = context.suspended
        let clockMismatch = raw.map { $0.read_time != now } ?? false
        let observation = consumer.update(clockMismatch ? nil : raw)
        let changedOwner = owner != observation.owner
        let baseline = changed || context.suspended || changedOwner
        if baseline {
            for i in factsSeen.indices { factsSeen[i] = 0 }
            for fact in observation.facts { factsSeen[fact.kind.rawValue] = fact.stamp.sequence }
        }
        owner = observation.owner
        if samples < Self.sampleLimit {
            samples += 1
            if changed || context.suspended || changedOwner { resets += 1 }
            let phase: Int
            switch observation.phase {
            case .unknown: phase = 0
            case .insertionObserved: phase = 1
            case .chamberObserved: phase = 2
            case .emptyObserved: phase = 3
            }
            phases[phase] += 1
            switch observation.supportPhase {
            case .unknown: support[0] += 1
            case .startObserved: support[1] += 1
            case .endObserved: support[2] += 1
            }
            switch observation.history {
            case .baseline: history[0] += 1
            case .contiguous: history[1] += 1
            case .incomplete: history[2] += 1
            }
            if !baseline {
                for fact in observation.facts where fact.freshness == .current && fact.stamp.sequence > factsSeen[fact.kind.rawValue] {
                    facts[fact.kind.rawValue] += 1; factsSeen[fact.kind.rawValue] = fact.stamp.sequence
                }
                let total = cycles + observation.completedSupportCycles.count
                if total > Self.sampleLimit { capped = true }
                cycles = min(Self.sampleLimit, total)
            }
            let flags = [context.inputBlocked || !context.positionalReady || context.worldRecentering,
                         context.poseReadyMask != 3, !context.slideAvailable, context.travelActive,
                         observation.owner == nil, observation.facts.contains { $0.freshness == .future },
                         observation.facts.contains { $0.freshness == .expired }, clockMismatch]
            for i in flags.indices where flags[i] { gates[i] += 1 }
        } else { capped = true }
        guard now - began! >= 5 else { return nil }
        window += 1
        let line = "schema=1 window=\(window) samples=\(samples) phases=\(phases.map(String.init).joined(separator: ",")) support=\(support.map(String.init).joined(separator: ",")) history=\(history.map(String.init).joined(separator: ",")) facts=\(facts.map(String.init).joined(separator: ",")) cycles=\(cycles) gates=\(gates.map(String.init).joined(separator: ",")) resets=\(resets) gap_ms=\(gapMs) capped=\(capped ? 1 : 0)"
        clearWindow(at: now)
        return line
    }
}
