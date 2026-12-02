import Foundation

// Separate observation channel. Render predictions, grip calibration and
// action recognition never consume or mutate this publisher's state.
final class KleptonObservedHandPairPublisher: @unchecked Sendable {
    struct Context {
        var session: UInt64
        var generation: UInt64
        var inputRevision: UInt64
        var originRevision: UInt64
    }
    struct Observation {
        var identity: UUID
        var time: Double
        var pose: [Float]
        var tracked: Bool
        init?(identity: UUID, time: Double, joints: KleptonHandJoints) {
            guard time.isFinite, time >= 0, joints.valid & 2 != 0 else { return nil }
            self.identity = identity
            self.time = time
            pose = Array(joints.poses[7..<14])
            tracked = joints.tracked & 2 != 0
        }
    }
    struct Summary {
        var status: Int32
        var epoch: UInt64
        var interpolatedMask: UInt32
        var ageMilliseconds: Double?
        var maximumSpanMilliseconds: Double?
    }
    private let mutex = NSLock()
    private let owner: UInt64
    private var retired = false
    private var lastPublicationTime: Double?
    private var identities: [UUID?] = [nil, nil]
    private var identityVersions: [UInt64] = [0, 0]

    init() {
        owner = kl_hand_observed_pair_begin()
        retired = owner == 0
    }
    deinit { finish() }
    func finish() {
        mutex.lock(); defer { mutex.unlock() }
        guard !retired else { return }
        retired = true
        kl_hand_observed_pair_retire(owner)
    }
    @discardableResult
    func publish(_ hands: [Observation?], context: Context, minimumObservationTime: Double,
                 at now: Double, allowed: Bool) -> Summary? {
        mutex.lock(); defer { mutex.unlock() }
        guard !retired else { return nil }
        if let lastPublicationTime, now.isFinite, now < lastPublicationTime { return nil }
        var input = kl_observed_pair_publication()
        input.context = .init(session: context.session, generation: context.generation,
                              input_revision: context.inputRevision, origin_revision: context.originRevision)
        input.received_at = now
        input.minimum_observation_time = minimumObservationTime
        input.allowed = allowed && hands.count == 2 ? 1 : 0
        var native = [kl_observed_wrist(), kl_observed_wrist()]
        for hand in 0...1 {
            guard now.isFinite, hands.indices.contains(hand), let observation = hands[hand] else { continue }
            if identities[hand] != observation.identity {
                guard identityVersions[hand] < UInt64.max else {
                    retired = true; kl_hand_observed_pair_retire(owner); return nil
                }
                identities[hand] = observation.identity
                identityVersions[hand] += 1
            }
            guard observation.pose.count == 7 else { continue }
            native[hand].time = observation.time
            native[hand].identity = identityVersions[hand]
            native[hand].valid = 1
            native[hand].tracked = observation.tracked ? 1 : 0
            let p = observation.pose
            native[hand].pose = (p[0],p[1],p[2],p[3],p[4],p[5],p[6])
        }
        input.hand = (native[0], native[1])
        guard kl_hand_observed_pair_publish(owner, &input) == 1 else { return nil }
        if now.isFinite { lastPublicationTime = now }
        var pair = kl_observed_pair_snapshot()
        let status = kl_hand_observed_pair_read(now, &pair)
        guard pair.owner == owner else { return nil }
        let ready = status == KL_OBSERVED_PAIR_READY
        return .init(status: status, epoch: pair.epoch, interpolatedMask: pair.interpolated_mask,
                     ageMilliseconds: ready ? (now-pair.time)*1000 : nil,
                     maximumSpanMilliseconds: ready ? max(pair.after.0.time-pair.before.0.time,
                                                          pair.after.1.time-pair.before.1.time)*1000 : nil)
    }
}
