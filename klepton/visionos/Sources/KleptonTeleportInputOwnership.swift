import Foundation
import simd

// Owns the shared thumb-middle channel, not permission to move. Keep one value
// per physical hand and feed the same unpredicted observation as the mapper.
// selectedOffhand means the physical offhand with point travel selected.
// Middle contact is then exclusively travel/cancel; little Menu stays separate.
// Room readiness, game movement mode and engine support deliberately do not
// enter this state machine: an unavailable teleport must not become Pause.
struct KleptonTeleportInputOwnership {
    enum Pointer { case pointing, bent, unavailable }
    private enum Contact { case neutral, teleport, unknown, recovery }
    struct Output {
        var reservesMiddle:Bool
        var filtersMiddleChannel:Bool
        var allowsTeleport:Bool
        var beganReservation:Bool
        var endedReservation:Bool
        var pointer:Pointer

        // Selected offhand routing never publishes secondary, even if raw
        // mapper/helper Float rounding disagrees at the release boundary.
        // Channel-local reservation leaves grip, ring-eject and dedicated
        // little-finger Menu intact. Actual travel has its own wider arbitration.
        func filtering(_ input:KleptonGestureOutput)->KleptonGestureOutput {
            var result=input
            if filtersMiddleChannel { result.secondary=false }
            return result
        }
    }

    private var contact:Contact = .recovery
    private var previousTime:Double?
    private var previousObservation:Double?
    private var invalidatedAt:Double?
    private var previousHand:Int?
    private var previousSelected:Bool?
    private var previousContext:UInt64?
    private var pointer:Pointer = .unavailable
    private var previousReservation=false

    private func finite(_ p:SIMD3<Float>?)->SIMD3<Float>? {
        guard let p,p.x.isFinite,p.y.isFinite,p.z.isFinite else{return nil}
        return p
    }
    private func measurePointer(_ sample:KleptonHandSample,scale:Float)->Pointer {
        guard let knuckle=finite(sample.fingers[0].knuckle),
              let middle=finite(sample.indexMiddle),let tip=finite(sample.fingers[0].tip) else{return .unavailable}
        let first=middle-knuckle,last=tip-middle,direction=tip-knuckle
        // Reuse travel's index geometry. A degenerate or merely short chain is
        // not positive evidence of a bent index.
        let lengths=[simd_length(first),simd_length(last),simd_length(direction)]
        guard lengths.allSatisfy({$0.isFinite && $0>0.005}) else{return .unavailable}
        let alignment=simd_dot(simd_normalize(first),simd_normalize(last))
        guard alignment.isFinite else{return .unavailable}
        if alignment<=0.75 {return .bent}
        return simd_length(direction)/scale>0.055 ? .pointing:.unavailable
    }
    private mutating func invalidate(at now:Double,observedAt:Double) {
        let currentObservation:Double?=now.isFinite && observedAt.isFinite
            && now-observedAt >= -0.02 && now-observedAt <= 0.1 ? observedAt:nil
        let finiteTimes=[now,currentObservation,previousTime,previousObservation,invalidatedAt]
            .compactMap{$0}.filter{$0.isFinite}
        invalidatedAt=finiteTimes.max()
        contact = .recovery;pointer = .unavailable
    }
    private mutating func output(selected:Bool)->Output {
        let reserves=contact == .teleport || contact == .unknown || contact == .recovery
        let result=Output(reservesMiddle:reserves,filtersMiddleChannel:selected || reserves,
            allowsTeleport:selected && (contact == .neutral || contact == .teleport),
            beganReservation:reserves && !previousReservation,
            endedReservation:!reserves && previousReservation,pointer:pointer)
        previousReservation=reserves
        return result
    }

    mutating func update(_ sample:KleptonHandSample,scale:Float,hand:Int,
                         observedAt:Double,now:Double,poseTracked:Bool,
                         selectedOffhand:Bool,context:UInt64)->Output {
        let changed=previousHand.map{$0 != hand} == true
            || previousSelected.map{$0 != selectedOffhand} == true
            || previousContext.map{$0 != context} == true
        let wasSelected=previousSelected == true
        previousHand=hand;previousSelected=selectedOffhand;previousContext=context
        // Leave an unrelated weapon hand alone, including slide release. A
        // held contact crossing roles is quarantined until observed release.
        if previousTime == nil && !selectedOffhand {contact = .neutral}
        if changed && (selectedOffhand || wasSelected || contact != .neutral) {
            invalidate(at:now,observedAt:observedAt)
        }
        let observes=(0...1).contains(hand) && now.isFinite && observedAt.isFinite
            && poseTracked && sample.tracked && sample.fingers.count==4
            && scale.isFinite && (0.65...1.5).contains(scale)
            && now-observedAt >= -0.02 && now-observedAt <= 0.1
        let clockChanged=previousTime.map{now<$0 || now-$0>0.15} == true
            || previousObservation.map{observedAt<$0} == true
        if !observes || clockChanged {
            if selectedOffhand || contact != .neutral {invalidate(at:now,observedAt:observedAt)}
            if now.isFinite {previousTime=now}
            return output(selected:selectedOffhand)
        }
        previousTime=now
        if let cutoff=invalidatedAt,observedAt<=cutoff {return output(selected:selectedOffhand)}
        if previousObservation==observedAt {return output(selected:selectedOffhand)}
        previousObservation=observedAt
        // Use valid same-frame endpoints, including inferred joints just as
        // the existing travel gesture does. Missing points cannot release a
        // contact; an entirely untracked hand was rejected above.
        guard let thumb=finite(sample.thumb),
              let middle=finite(sample.fingers[1].tip) else {
            if selectedOffhand || contact != .neutral {contact = .recovery;pointer = .unavailable}
            return output(selected:selectedOffhand)
        }
        let distance=simd_distance(thumb,middle)/scale
        guard distance.isFinite else {
            if selectedOffhand || contact != .neutral {contact = .recovery;pointer = .unavailable}
            return output(selected:selectedOffhand)
        }
        let pinch=max(0,min(1,(0.05-distance)/0.025))
        pointer=measurePointer(sample,scale:scale)
        // This is the mapper's existing middle-channel release threshold,
        // separate from the travel intent's stricter release/neutral dwell.
        if pinch<=0.35 {
            contact = .neutral;invalidatedAt=nil
        } else if selectedOffhand && contact == .neutral {
            switch pointer {
            case .pointing:contact = .teleport
            case .bent,.unavailable:contact = .unknown
            }
        }
        return output(selected:selectedOffhand)
    }
}
