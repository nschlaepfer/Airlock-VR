import Foundation

/// Read-only interpretation of the native *latest-per-kind* event history.
/// These are game callback observations, not hand/weapon ownership, slide
/// contact, attempted reloads, failures, or permission to issue an action.
/// Call only on one serial owner. The adapter supplies the unmodified result of
/// kl_hand_gameplay_context_read (nil when it returns zero).
struct KleptonReloadContext {
    struct Policy: Equatable, Sendable {
        let maximumEventAge: Double
        init?(maximumEventAge: Double) {
            guard maximumEventAge.isFinite, maximumEventAge > 0 else { return nil }
            self.maximumEventAge = maximumEventAge
        }
    }
    struct Owner: Equatable, Sendable {
        let source: UInt64
        let generation: UInt64
    }
    struct Stamp: Equatable, Sendable {
        let sequence: UInt64
        let time: Double
    }
    enum Kind: Int, CaseIterable, Sendable {
        case insertion, chamber, empty, supportStart, supportEnd
    }
    enum Freshness: Equatable, Sendable { case future, current, expired }
    struct Fact: Equatable, Sendable {
        let kind: Kind
        let stamp: Stamp
        /// Signed event age, independent of the publisher heartbeat age.
        let age: Double
        let freshness: Freshness
    }
    enum Phase: Equatable, Sendable {
        case unknown, insertionObserved, chamberObserved, emptyObserved
    }
    enum SupportPhase: Equatable, Sendable {
        case unknown, startObserved, endObserved
    }
    enum Problem: Equatable, Sendable {
        case unavailable, malformed, backwardClock, olderSnapshot
        case unobservedPrefix, coalescedEvents, deferredOverflow
    }
    enum History: Equatable, Sendable {
        case baseline, contiguous, incomplete(Problem)
    }
    struct SupportCycle: Equatable, Sendable {
        let owner: Owner
        let start: Stamp
        let end: Stamp
    }
    struct Observation: Equatable, Sendable {
        let owner: Owner?
        let readTime: Double?
        /// A negative value remains negative; it is not fresh-positive proof.
        let heartbeatAge: Double?
        let phase: Phase
        let supportPhase: SupportPhase
        let facts: [Fact]
        /// Incomplete is sticky within the current observation epoch. A later
        /// complete cycle proves only its own fully observed callback interval.
        let history: History
        /// This read retired stream continuity. Unlike `history`, this is not
        /// sticky; later fully observed transitions can be used independently.
        let streamDiscontinuity: Bool
        let deferredEventCount: Int
        /// Delivered once. Never an attempt/failure counter. A duplicate start
        /// cannot begin another cycle; an insertion/chamber/empty retires one.
        let completedSupportCycles: [SupportCycle]
        /// Once-only start transition observed in the ordered stream. A later
        /// end in this batch cancels it; reload facts do not end support state.
        /// Baselines, duplicate starts, gaps and unavailable reads emit none.
        let newSupportStart: Stamp?
    }

    private struct Event: Equatable {
        let kind: Kind
        let stamp: Stamp
    }
    private struct Snapshot {
        let owner: Owner
        let sequence: UInt64
        let heartbeat: Double
        let heartbeatAge: Double
        let readTime: Double
        let grabState: Int32
        let events: [Event]

        init?(_ raw: kl_hand_gameplay_context) {
            guard raw.schema == KLHG_CONTEXT_SCHEMA,
                  raw.bytes == MemoryLayout<kl_hand_gameplay_context>.size,
                  // Native source IDs must be exactly representable in Lua.
                  raw.source > 0, raw.source <= 9_007_199_254_740_991,
                  raw.generation > 0,
                  raw.read_time.isFinite, raw.read_time >= 0,
                  raw.heartbeat_time.isFinite, raw.heartbeat_time >= 0,
                  raw.heartbeat_age.isFinite,
                  raw.heartbeat_age == raw.read_time - raw.heartbeat_time,
                  // Exact native transport contract, not an event-age policy.
                  raw.read_time >= raw.heartbeat_time - 0.02,
                  raw.heartbeat_age <= 0.35,
                  raw.present_events & ~UInt32(31) == 0 else { return nil }
            owner = Owner(source: raw.source, generation: raw.generation)
            sequence = raw.sequence
            heartbeat = raw.heartbeat_time
            heartbeatAge = raw.heartbeat_age
            readTime = raw.read_time
            grabState = raw.grab_state
            let stamps = [raw.magazine_inserted, raw.round_chambered,
                          raw.chamber_empty, raw.grab_started, raw.grab_ended]
            var found: [Event] = []
            for kind in Kind.allCases {
                let stamp = stamps[kind.rawValue]
                let present = raw.present_events & (UInt32(1) << kind.rawValue) != 0
                if present {
                    guard stamp.sequence > 0, stamp.sequence <= sequence,
                          stamp.time.isFinite, stamp.time >= 0,
                          stamp.time <= heartbeat else { return nil }
                    found.append(Event(kind: kind, stamp: Stamp(sequence: stamp.sequence,
                                                               time: stamp.time)))
                } else if stamp.sequence != 0 || stamp.time != 0 { return nil }
            }
            found.sort { $0.stamp.sequence < $1.stamp.sequence }
            for pair in zip(found, found.dropFirst()) {
                guard pair.0.stamp.sequence < pair.1.stamp.sequence,
                      pair.0.stamp.time <= pair.1.stamp.time else { return nil }
            }
            if let last = found.last, last.stamp.sequence != sequence { return nil }
            let lastGrab = found.last { $0.kind == .supportStart || $0.kind == .supportEnd }
            let expected: Int32 = lastGrab.map { $0.kind == .supportStart ? 1 : 2 } ?? 0
            guard grabState == expected else { return nil }
            events = found
        }
    }

    let policy: Policy
    private var highWater: Snapshot?
    private var observing = false
    private var historyProblem: Problem?
    private var deferred: [Event] = []
    private var supportState: Int32 = 0
    private var pendingStart: Stamp?

    init(policy: Policy) { self.policy = policy }

    /// Retires pending evidence for caller context/role changes. Replay fences
    /// survive reset; construct a new consumer only for a new native lifetime.
    mutating func reset() {
        observing = false
        historyProblem = nil
        deferred.removeAll(keepingCapacity: true)
        supportState = 0
        pendingStart = nil
    }

    mutating func update(_ raw: kl_hand_gameplay_context?) -> Observation {
        guard let raw else { return unavailable(.unavailable) }
        guard let sample = Snapshot(raw) else { return unavailable(.malformed) }
        if let old = highWater {
            guard sample.readTime >= old.readTime, sample.heartbeat >= old.heartbeat else {
                return unavailable(.backwardClock)
            }
            guard sample.owner.source >= old.owner.source,
                  sample.owner.generation >= old.owner.generation,
                  sample.sequence >= old.sequence,
                  sample.owner.source == old.owner.source ||
                    sample.owner.generation > old.owner.generation else {
                return unavailable(.olderSnapshot)
            }
            if sample.owner == old.owner {
                // Within an epoch, retained facts cannot disappear, regress or
                // change without consuming a new global event sequence number.
                for event in old.events {
                    guard let next = sample.events.first(where: { $0.kind == event.kind }),
                          next.stamp == event.stamp ||
                            (next.stamp.sequence > old.sequence && next.stamp.time >= old.heartbeat)
                    else { return unavailable(.olderSnapshot) }
                }
                for event in sample.events where !old.events.contains(where: { $0.kind == event.kind }) {
                    guard event.stamp.sequence > old.sequence,
                          event.stamp.time >= old.heartbeat else { return unavailable(.olderSnapshot) }
                }
            }
        }

        let previous = highWater
        highWater = sample
        let baseline = !observing || previous?.owner != sample.owner
        if baseline {
            reset()
            observing = true
            // Retained history at attach is not a stream of newly seen events.
            // In particular, an already active grab cannot acquire a start.
            supportState = sample.grabState
            if !sample.events.isEmpty { historyProblem = .unobservedPrefix }
            return observation(sample, baseline: true, cycles: [], start: nil, discontinuity: true)
        }

        let oldSequence = previous!.sequence
        let added = sample.events.filter { $0.stamp.sequence > oldSequence }
        let delta = sample.sequence - oldSequence // guarded nondecreasing above
        let contiguous = delta == UInt64(added.count) && added.enumerated().allSatisfy {
            $0.element.stamp.sequence - oldSequence == UInt64($0.offset) + 1
        }
        guard contiguous else {
            retireForGap(.coalescedEvents, sample: sample)
            return observation(sample, baseline: false, cycles: [], start: nil, discontinuity: true)
        }
        deferred.append(contentsOf: added)
        // Bound storage to the native history's five distinct event kinds.
        // A faster-than-read future burst is explicitly incomplete, not guessed.
        guard deferred.count <= Kind.allCases.count else {
            retireForGap(.deferredOverflow, sample: sample)
            return observation(sample, baseline: false, cycles: [], start: nil, discontinuity: true)
        }
        var cycles: [SupportCycle] = []
        var newSupportStart: Stamp?
        if let start = pendingStart, sample.readTime - start.time > policy.maximumEventAge {
            pendingStart = nil
        }
        while let event = deferred.first, event.stamp.time <= sample.readTime {
            deferred.removeFirst()
            let current = sample.readTime - event.stamp.time <= policy.maximumEventAge
            switch event.kind {
            case .insertion, .chamber, .empty:
                pendingStart = nil
                // A result earlier in this same batch cannot span a subsequent
                // reload-state transition or be attached to its new insertion.
                cycles.removeAll(keepingCapacity: true)
            case .supportStart:
                if supportState != 1 && current {
                    pendingStart = event.stamp
                    newSupportStart = event.stamp
                }
                supportState = 1
            case .supportEnd:
                newSupportStart = nil
                if current, let start = pendingStart,
                   event.stamp.sequence > start.sequence,
                   event.stamp.time >= start.time,
                   sample.readTime - start.time <= policy.maximumEventAge {
                    cycles.append(SupportCycle(owner: sample.owner, start: start, end: event.stamp))
                }
                pendingStart = nil
                supportState = 2
            }
        }
        return observation(sample, baseline: false, cycles: cycles, start: newSupportStart)
    }

    private mutating func retireForGap(_ reason: Problem, sample: Snapshot) {
        historyProblem = reason
        pendingStart = nil
        deferred.removeAll(keepingCapacity: true)
        supportState = sample.grabState
    }

    private mutating func unavailable(_ reason: Problem) -> Observation {
        reset()
        return Observation(owner: nil, readTime: nil, heartbeatAge: nil,
                           phase: .unknown, supportPhase: .unknown, facts: [],
                           history: .incomplete(reason), streamDiscontinuity: true, deferredEventCount: 0,
                           completedSupportCycles: [], newSupportStart: nil)
    }

    private func observation(_ sample: Snapshot, baseline: Bool,
                             cycles: [SupportCycle], start: Stamp?, discontinuity: Bool = false) -> Observation {
        let facts = sample.events.map { event -> Fact in
            let age = sample.readTime - event.stamp.time
            let freshness: Freshness = age < 0 ? .future :
                (age <= policy.maximumEventAge ? .current : .expired)
            return Fact(kind: event.kind, stamp: event.stamp, age: age, freshness: freshness)
        }
        let lastReload = facts.last { [.insertion, .chamber, .empty].contains($0.kind) }
        let phase: Phase
        if let fact = lastReload, fact.freshness == .current {
            switch fact.kind {
            case .insertion: phase = .insertionObserved
            case .chamber: phase = .chamberObserved
            case .empty: phase = .emptyObserved
            default: phase = .unknown
            }
        } else { phase = .unknown }
        let lastSupport = facts.last { $0.kind == .supportStart || $0.kind == .supportEnd }
        let support: SupportPhase
        if let fact = lastSupport, fact.freshness == .current {
            support = fact.kind == .supportStart ? .startObserved : .endObserved
        } else { support = .unknown }
        return Observation(owner: sample.owner, readTime: sample.readTime,
                           heartbeatAge: sample.heartbeatAge, phase: phase,
                           supportPhase: support, facts: facts,
                           history: historyProblem.map(History.incomplete) ??
                            (baseline ? .baseline : .contiguous),
                           streamDiscontinuity: discontinuity,
                           deferredEventCount: deferred.count,
                           completedSupportCycles: cycles, newSupportStart: start)
    }
}
