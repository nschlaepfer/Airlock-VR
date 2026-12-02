import Foundation

// Every accepted input is an exact production C context_read result. Invalid
// struct mutation is used only for rejection tests. Game callbacks/times are
// synthetic; this is no proof of physical contact, reloads, or game behavior.
private typealias Consumer = KleptonReloadContext
private var checks = 0
private var acceptedReads = 0
private func check(_ condition: @autoclosure () -> Bool, _ label: String,
                   file: StaticString = #file, line: UInt = #line) {
    checks += 1
    if !condition() { fatalError("\(label)", file: file, line: line) }
}
private func consumer(age: Double = 2) -> Consumer {
    Consumer(policy: Consumer.Policy(maximumEventAge: age)!)
}
private func activate(_ time: Double = 1) -> UInt64 {
    reload_context_fixture_reset()
    let source = kl_hand_gameplay_new_source()
    check(source != 0 && kl_hand_gameplay_publish(source, 0, time) == 1, "activate")
    return source
}
private func publish(_ source: UInt64, _ kind: Int32, _ time: Double) {
    check(kl_hand_gameplay_publish(source, kind, time) == 1, "publish \(kind)")
}
private func read(_ time: Double) -> kl_hand_gameplay_context? {
    var value = kl_hand_gameplay_context()
    if kl_hand_gameplay_context_read(time, &value) != 1 { return nil }
    acceptedReads += 1
    return value
}
private func observe(_ value: inout Consumer, _ time: Double) -> Consumer.Observation {
    value.update(read(time))
}
private func kind(_ value: Consumer.Observation, _ kind: Consumer.Kind) -> Consumer.Fact? {
    value.facts.first { $0.kind == kind }
}

private func lifecycle() {
    let source = activate()
    var c = consumer()
    var o = observe(&c, 1)
    check(o.history == .baseline && o.phase == .unknown, "empty baseline")
    publish(source, 2, 1.01); o = observe(&c, 1.01)
    check(o.phase == .insertionObserved && o.history == .contiguous, "insertion observed")
    let inserted = kind(o, .insertion)!.stamp
    publish(source, 6, 1.02); o = observe(&c, 1.02)
    check(o.supportPhase == .startObserved && o.completedSupportCycles.isEmpty, "start alone")
    publish(source, 7, 1.03); o = observe(&c, 1.03)
    check(o.completedSupportCycles.count == 1, "one observed ordered interval")
    let cycle = o.completedSupportCycles[0]
    check(cycle.owner == o.owner && cycle.start.sequence == inserted.sequence + 1 &&
          cycle.end.sequence == inserted.sequence + 2, "exact native interval ids")
    check(kind(o, .insertion)!.stamp == inserted, "grab preserves insertion fact")
    o = observe(&c, 1.03)
    check(o.completedSupportCycles.isEmpty, "same read no duplicate")
    publish(source, 3, 1.04); o = observe(&c, 1.04)
    check(o.phase == .chamberObserved, "chamber observed, not loaded inference")
    publish(source, 4, 1.05); o = observe(&c, 1.05)
    check(o.phase == .emptyObserved, "empty supersedes chamber")
    publish(source, 2, 1.06); o = observe(&c, 1.06)
    check(o.phase == .insertionObserved && kind(o, .chamber) != nil,
          "old chamber retained but cannot override later insertion")
    publish(source, 6, 1.07); _ = observe(&c, 1.07)
    publish(source, 5, 1.08); o = observe(&c, 1.08)
    check(o.owner!.generation > cycle.owner.generation && o.facts.isEmpty,
          "clear/eject invalidates generation and facts")
    publish(source, 7, 1.09); o = observe(&c, 1.09)
    check(o.completedSupportCycles.isEmpty, "end cannot cross clear")
}

private func duplicateAndCrossing() {
    let source = activate()
    var c = consumer(); _ = observe(&c, 1)
    publish(source, 6, 1.01); _ = observe(&c, 1.01)
    publish(source, 6, 1.02); _ = observe(&c, 1.02)
    publish(source, 6, 1.02); _ = observe(&c, 1.02)
    publish(source, 7, 1.03)
    let o = observe(&c, 1.03)
    check(o.completedSupportCycles.count == 1 && o.completedSupportCycles[0].start.sequence == 1,
          "duplicate starts preserve original observed start")
    publish(source, 7, 1.04)
    check(observe(&c, 1.04).completedSupportCycles.isEmpty, "duplicate end no repeat")
    for (offset, event) in [Int32(2), 3, 4].enumerated() {
        let t = 1.05 + Double(offset) * 0.04
        publish(source, 6, t); _ = observe(&c, t)
        publish(source, event, t + 0.01); _ = observe(&c, t + 0.01)
        publish(source, 7, t + 0.02)
        check(observe(&c, t + 0.02).completedSupportCycles.isEmpty,
              "cycle cannot cross reload event \(event)")
    }
    publish(source, 6, 1.2); _ = observe(&c, 1.2)
    c.reset()
    publish(source, 7, 1.21)
    check(observe(&c, 1.21).completedSupportCycles.isEmpty, "caller context reset retires cycle")
}

private func gapsAndAttach() {
    let source = activate()
    var c = consumer(); _ = observe(&c, 1)
    for e in [Int32(6), 7, 6, 7] { publish(source, e, 1.01) }
    var o = observe(&c, 1.01)
    check(o.history == .incomplete(.coalescedEvents) && o.completedSupportCycles.isEmpty,
          "two hidden cycles are a gap, not two attempts or even one proven cycle")
    publish(source, 6, 1.02); _ = observe(&c, 1.02)
    publish(source, 7, 1.03); o = observe(&c, 1.03)
    check(o.completedSupportCycles.count == 1 && o.history == .incomplete(.coalescedEvents),
          "new contiguous interval is observed without repairing older gap")
    var late = consumer()
    o = observe(&late, 1.04)
    check(o.history == .incomplete(.unobservedPrefix) && o.completedSupportCycles.isEmpty,
          "attach does not replay retained cycle")
    publish(source, 6, 1.05); _ = observe(&late, 1.05)
    _ = late.update(nil)
    publish(source, 7, 1.06)
    check(observe(&late, 1.06).completedSupportCycles.isEmpty, "unavailable then reacquire no backcount")
    publish(source, 6, 1.07)
    var alreadyHeld = consumer(); _ = observe(&alreadyHeld, 1.07)
    publish(source, 6, 1.08); _ = observe(&alreadyHeld, 1.08)
    publish(source, 7, 1.09)
    check(observe(&alreadyHeld, 1.09).completedSupportCycles.isEmpty,
          "baseline-held duplicate start cannot fabricate acquisition")
}

private func agesAndClocks() {
    let source = activate()
    var c = consumer(age: 0.15); _ = observe(&c, 1)
    publish(source, 2, 1.01); _ = observe(&c, 1.01)
    publish(source, 1, 1.2)
    var o = observe(&c, 1.2)
    check(o.heartbeatAge == 0 && kind(o, .insertion)!.freshness == .expired && o.phase == .unknown,
          "fresh heartbeat cannot refresh insertion")
    publish(source, 6, 1.21); _ = observe(&c, 1.21)
    publish(source, 1, 1.4); _ = observe(&c, 1.4)
    publish(source, 7, 1.41)
    check(observe(&c, 1.41).completedSupportCycles.isEmpty, "expired start cannot complete qualified cycle")
    let retained = read(1.41)!
    publish(source, 6, 1.42); _ = observe(&c, 1.42)
    check(c.update(retained).history == .incomplete(.backwardClock), "delayed read invalidates consumer")
    publish(source, 7, 1.43)
    check(observe(&c, 1.43).completedSupportCycles.isEmpty, "backward read retires pending evidence")
    check(read(1.3) == nil, "native outside future tolerance unavailable")
    _ = c.update(nil)
    check(observe(&c, 1.44).completedSupportCycles.isEmpty, "recover native reader without old cycle")
    check(read(2) == nil, "actual native lease expires")
    _ = c.update(nil)
    publish(source, 1, 2.01); o = observe(&c, 2.01)
    check(o.facts.isEmpty && o.phase == .unknown, "lease reacquire cleared history")
    publish(source, 2, 2.02); _ = observe(&c, 2.02)
    check(kl_hand_gameplay_publish(source, 6, 2.01) == 0, "native publisher clock rejected")
    o = observe(&c, 2.02)
    check(o.facts.isEmpty, "incompatible producer clock changes generation")
    check(read(.nan) == nil && read(.infinity) == nil, "native invalid read clocks unavailable")
}

private func futureEvents() {
    let source = activate(1.9)
    var c = consumer(); _ = observe(&c, 1.99)
    publish(source, 6, 2)
    var o = observe(&c, 1.99)
    check(o.heartbeatAge! < 0 && o.deferredEventCount == 1 && o.supportPhase == .unknown &&
          kind(o, .supportStart)!.freshness == .future, "future start explicitly deferred")
    publish(source, 7, 2); o = observe(&c, 1.99)
    check(o.deferredEventCount == 2 && o.completedSupportCycles.isEmpty, "future end not yet cycle")
    o = observe(&c, 2)
    check(o.deferredEventCount == 0 && o.completedSupportCycles.count == 1,
          "same sequence becomes observable once read catches up")
    check(o.completedSupportCycles[0].start.time == o.completedSupportCycles[0].end.time &&
          o.completedSupportCycles[0].start.sequence < o.completedSupportCycles[0].end.sequence,
          "same-clock distinct sequences preserve ordered observations")
    check(observe(&c, 2).completedSupportCycles.isEmpty, "future interval delivered once")
    for e in [Int32(6), 7, 6, 7] {
        publish(source, e, 2.02); _ = observe(&c, 2.01)
    }
    o = observe(&c, 2.02)
    check(o.completedSupportCycles.count == 2, "two individually seen deferred intervals delivered exactly")
    check(observe(&c, 2.02).completedSupportCycles.isEmpty, "two intervals not replayed")
    for e in [Int32(6), 7, 6, 7, 6, 7] {
        publish(source, e, 2.04); o = observe(&c, 2.03)
    }
    check(o.history == .incomplete(.deferredOverflow) && o.completedSupportCycles.isEmpty,
          "bounded future queue refuses overflow")
    check(observe(&c, 2.04).completedSupportCycles.isEmpty, "overflow never backfills cycles")
}

private func fencesAndReadOnly() {
    let source = activate()
    var c = consumer(age: 0.15); _ = observe(&c, 1)
    publish(source, 3, 1.01); let oldChamber = read(1.01)!; _ = c.update(oldChamber)
    publish(source, 2, 1.01); let newInsertion = read(1.01)!
    check(c.update(newInsertion).phase == .insertionObserved, "same clock higher sequence accepted")
    check(c.update(oldChamber).history == .incomplete(.olderSnapshot),
          "same clock lower sequence cannot replay old chamber")
    check(c.update(newInsertion).phase == .insertionObserved, "exact latest snapshot can reacquire")
    publish(source, 5, 1.01); let cleared = read(1.01)!; _ = c.update(cleared)
    check(c.update(newInsertion).history == .incomplete(.olderSnapshot),
          "same clock lower generation cannot restore cleared insertion")
    check(c.update(cleared).facts.isEmpty, "latest clear reacquires without facts")
    publish(source, 3, 1.02); _ = observe(&c, 1.02)
    publish(source, 1, 1.2); _ = observe(&c, 1.2)
    publish(source, 2, 1.21)
    let exact = read(1.21)!
    var before = kl_hand_gameplay_frame()
    check(kl_hand_gameplay_read(1.21, &before) == 1, "legacy before consumer")
    let o = c.update(exact)
    check(kind(o, .chamber)!.freshness == .expired && o.phase == .insertionObserved,
          "stale chamber cannot overrule fresh insertion")
    let after = read(1.21)!
    var legacy = kl_hand_gameplay_frame()
    check(kl_hand_gameplay_read(1.21, &legacy) == 1, "legacy after consumer")
    check(exact.source == after.source && exact.generation == after.generation &&
          exact.sequence == after.sequence && exact.magazine_inserted.sequence == after.magazine_inserted.sequence &&
          exact.round_chambered.time == after.round_chambered.time && exact.heartbeat_time == after.heartbeat_time,
          "consumer cannot mutate native context")
    check(before.source == legacy.source && before.generation == legacy.generation &&
          before.sequence == legacy.sequence && before.event == legacy.event &&
          before.event_time == legacy.event_time && before.heartbeat_time == legacy.heartbeat_time,
          "consumer cannot mutate legacy HUD")
    publish(source, 6, 1.23); _ = observe(&c, 1.22)
    publish(source, 7, 1.23); _ = observe(&c, 1.22)
    c.reset()
    check(observe(&c, 1.23).completedSupportCycles.isEmpty,
          "caller reset retires even future not-yet-processed evidence")
}

private func ownersAndCounters() {
    let source = activate()
    var c = consumer(); _ = observe(&c, 1)
    publish(source, 2, 1.01); publish(source, 6, 1.01)
    let old = read(1.01)!; _ = c.update(old)
    let newer = kl_hand_gameplay_new_source(); publish(newer, 0, 1.01)
    let fresh = read(1.01)!
    check(c.update(fresh).owner?.source == newer, "new owner")
    check(c.update(old).history == .incomplete(.olderSnapshot), "same-clock old owner cannot reclaim")
    check(c.update(fresh).completedSupportCycles.isEmpty, "reacquire newest baseline only")
    check(kl_hand_gameplay_publish(source, 0, 1.02) == 0, "native old activation cannot reclaim")
    publish(newer, 6, 1.02); _ = observe(&c, 1.02)
    publish(newer, 7, 1.03)
    check(observe(&c, 1.03).completedSupportCycles.count == 1, "new owner independent interval")

    let boundary = activate(10)
    reload_context_fixture_counters(UInt64.max - 2, UInt64.max, boundary)
    var b = consumer(); _ = observe(&b, 10)
    publish(boundary, 6, 10.01); _ = observe(&b, 10.01)
    publish(boundary, 7, 10.01)
    let o = observe(&b, 10.01)
    check(o.completedSupportCycles.count == 1 && o.completedSupportCycles[0].end.sequence == UInt64.max,
          "max event counter does not wrap consumer arithmetic")
    check(kl_hand_gameplay_publish(boundary, 6, 10.02) == 0 && read(10.02) == nil,
          "native exhausted event counter unavailable")
    check(b.update(nil).phase == .unknown, "counter exhaustion unknown")
    let last = activate(20)
    reload_context_fixture_counters(0, UInt64.max, 9_007_199_254_740_990)
    let lastSource = kl_hand_gameplay_new_source()
    check(lastSource == 9_007_199_254_740_991 && kl_hand_gameplay_new_source() == 0,
          "native source boundary fails without wrap")
    check(kl_hand_gameplay_publish(last, 5, 20.01) == 0 && read(20.01) == nil,
          "native generation boundary unavailable")
}

private func malformedRejection() {
    check(Consumer.Policy(maximumEventAge: 0) == nil &&
          Consumer.Policy(maximumEventAge: -.infinity) == nil &&
          Consumer.Policy(maximumEventAge: .nan) == nil &&
          Consumer.Policy(maximumEventAge: -.leastNonzeroMagnitude) == nil,
          "explicit policy finite positive")
    let source = activate(); publish(source, 2, 1.01)
    let exact = read(1.01)!
    let mutations: [(inout kl_hand_gameplay_context) -> Void] = [
        { $0.schema = 2 }, { $0.bytes = 0 }, { $0.source = 0 }, { $0.source = UInt64.max },
        { $0.generation = 0 },
        { $0.read_time = .nan }, { $0.heartbeat_time = .infinity },
        { $0.heartbeat_age = 0.1 }, { $0.present_events = 32 },
        { $0.magazine_inserted.sequence = 0 }, { $0.magazine_inserted.time = .nan },
        { $0.magazine_inserted.time = 2 }, { $0.grab_state = 1 },
        { $0.present_events = 0 }, { $0.sequence = 0 },
        { $0.present_events |= 2; $0.round_chambered = $0.magazine_inserted },
    ]
    for mutation in mutations {
        var bad = exact; mutation(&bad)
        var c = consumer()
        let result = c.update(bad)
        check(result.owner == nil && result.phase == .unknown && result.completedSupportCycles.isEmpty,
              "mutated malformed snapshot always rejected")
    }
}

private func exhaustiveBatches() {
    // Exhaust all <=5-event batches over the five observed callback kinds.
    // Independent oracle knows the full published batch, but only calls a
    // batch recoverable when no same-kind event was overwritten in native C.
    let events: [Int32] = [2, 3, 4, 6, 7]
    var cases = 0
    for length in 1...5 {
        let combinations = Int(pow(5.0, Double(length)))
        for encoded in 0..<combinations {
            var digits = encoded
            var batch: [Int32] = []
            for _ in 0..<length { batch.append(events[digits % 5]); digits /= 5 }
            let source = activate()
            var c = consumer(); _ = observe(&c, 1)
            for event in batch { publish(source, event, 1.01) }
            let o = observe(&c, 1.01)
            var expected = 0
            if Set(batch).count == batch.count {
                var start = false
                for event in batch {
                    if event == 6 { start = true }
                    else if event == 7 { if start { expected += 1 }; start = false }
                    else { start = false; expected = 0 }
                }
                check(o.history == .contiguous, "unique retained batch gapless")
            } else {
                check(o.history == .incomplete(.coalescedEvents), "overwritten batch explicit gap")
            }
            check(o.completedSupportCycles.count == expected, "exact recoverable batch cycle count")
            check(observe(&c, 1.01).completedSupportCycles.isEmpty, "batch not delivered twice")
            cases += 1
        }
    }
    check(cases == 3905, "all bounded batch combinations")
}

@main private struct TestMain {
    static func main() {
        lifecycle(); duplicateAndCrossing(); gapsAndAttach(); agesAndClocks()
        futureEvents(); fencesAndReadOnly(); ownersAndCounters(); malformedRejection(); exhaustiveBatches()
        print("\(checks) checks; \(acceptedReads) production C snapshots; 3905 exhaustive batches. Host read-only callback evidence, not gameplay acceptance.")
    }
}
