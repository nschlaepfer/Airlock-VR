import Foundation

// Negative arbitration only: an observed pistol-support interval excludes the
// offhand virtual stick. It never presses Fire/ReleaseSlide, changes grip, or
// asserts physical slide contact/weapon ownership. One serial controller owner.
struct KleptonPistolSupportContext {
    struct Context: Equatable {
        let session, roomGeneration, inputRevision, worldOriginRevision: UInt64
        let weaponHand: Int
        let actionEpoch, teleportEpoch: UInt64
        let posesFresh, positionalReady, inputBlocked, worldRecentering: Bool
        let actionAvailable, travelActive: Bool
        fileprivate var key: Key {
            Key(session: session, roomGeneration: roomGeneration,
                inputRevision: inputRevision, worldOriginRevision: worldOriginRevision,
                weaponHand: weaponHand, actionEpoch: actionEpoch, teleportEpoch: teleportEpoch)
        }
        fileprivate var eligible: Bool {
            session > 0 && (0...1).contains(weaponHand) && posesFresh && positionalReady && !inputBlocked &&
                !worldRecentering && actionAvailable && actionEpoch > 0 && actionEpoch < UInt64.max && !travelActive
        }
    }
    fileprivate struct Key: Equatable {
        let session, roomGeneration, inputRevision, worldOriginRevision: UInt64
        let weaponHand: Int
        let actionEpoch, teleportEpoch: UInt64
    }
    struct Admission: Equatable {
        let owner: KleptonReloadContext.Owner
        let start: KleptonReloadContext.Stamp
    }
    enum Reason: String {
        case waiting, admitted, continuing, ended, unavailable
        case contextChanged = "context_changed", historyLost = "history_lost"
        case invalidClock = "invalid_clock", frameGap = "frame_gap"
    }
    struct Output: Equatable {
        let offhand: Int?
        let admission: Admission?
        let reason: Reason
        var excludesStick: Bool { admission != nil }
    }
    // Fresh admission reuses the native transport's350ms lease. Continuation
    // below is context-bounded, not a refreshed event age or an action lease.
    private var consumer = KleptonReloadContext(policy: .init(maximumEventAge: 0.35)!)
    private var previousKey: Key?
    private var previousEligible = false
    private var lastTime: Double?
    private var admitted: Admission?

    mutating func suspend() {
        consumer.reset(); previousKey = nil; previousEligible = false
        lastTime = nil; admitted = nil
    }

    mutating func update(_ raw: kl_hand_gameplay_context?, at now: Double,
                         context: Context) -> Output {
        let offhand = (0...1).contains(context.weaponHand) ? 1 - context.weaponHand : nil
        func result(_ reason: Reason, _ admission: Admission? = nil) -> Output {
            Output(offhand: offhand, admission: admission, reason: reason)
        }
        guard now.isFinite, now >= 0, raw.map({ $0.read_time == now }) ?? true,
              lastTime.map({ now >= $0 }) ?? true else {
            suspend(); return result(.invalidClock)
        }
        let gap = lastTime.map { now - $0 > 0.15 } ?? false
        let changed = previousKey != context.key || previousEligible != context.eligible
        previousKey = context.key; previousEligible = context.eligible; lastTime = now
        if changed || gap || !context.eligible { consumer.reset(); admitted = nil }
        let observation = consumer.update(raw)
        guard context.eligible else { return result(.unavailable) }
        guard let owner = observation.owner else { admitted = nil; return result(.unavailable) }
        guard !observation.streamDiscontinuity else {
            admitted = nil
            return result(gap ? .frameGap : changed ? .contextChanged : .historyLost)
        }
        let support = observation.facts.last { $0.kind == .supportStart || $0.kind == .supportEnd }
        let lastEnd = observation.facts.first { $0.kind == .supportEnd }?.stamp
        var endedInterval = false
        if let current = admitted, let lastEnd, lastEnd.sequence > current.start.sequence {
            // Latest-per-kind snapshots can contain END_A then a future or
            // current START_B. Never carry A across that known end or borrow
            // B's latest-kind value to silently renew the old admission.
            admitted = nil; endedInterval = true
        }
        // A newer retained duplicate start is still the same state, not a new
        // admission. Keep the original admitted stamp and its original time.
        if let current = admitted {
            guard current.owner == owner, let support, support.kind == .supportStart,
                  support.stamp.sequence >= current.start.sequence else {
                admitted = nil; return result(.ended)
            }
            return result(.continuing, current)
        }
        guard let start = observation.newSupportStart,
              start.time <= now, now - start.time <= 0.35,
              lastEnd.map({ $0.sequence < start.sequence }) ?? true,
              let support, support.kind == .supportStart,
              support.stamp.sequence >= start.sequence else { return result(endedInterval ? .ended : .waiting) }
        let value = Admission(owner: owner, start: start)
        admitted = value
        return result(.admitted, value)
    }
}
