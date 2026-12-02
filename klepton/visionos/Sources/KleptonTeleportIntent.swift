import Foundation

// The explicit-token path requires a game-validated destination. The native
// engine path asks Alyx to release its own validated arc; it never fabricates
// a destination token or directly moves the player. The adapter must preserve
// cancellation separately from deliberate release in either path.
struct KleptonTeleportObservation {
    enum DestinationAuthority {case explicitToken,nativeEngine}
    var time: Double
    var observedAt: Double
    var hand: Int
    var context: UInt64 = 0 // Change for handedness, scene or input-mode changes.
    var tracked = true
    var pointing = true
    var pinch: Float?
    var targetValid = false
    var targetToken: UInt64? // Stable destination identity supplied by the game adapter.
    var destinationAuthority:DestinationAuthority = .explicitToken
    var competingInteraction = false
    var cancelRequested = false
    var engineInterrupted = false
}

// Consume each native receipt once. Holding a cancelled gesture cannot rearm
// it, but an old receipt must not continually reset fresh neutral observations.
struct KleptonTeleportEngineFeedback {
    private var reportedEpoch:UInt64?
    mutating func consume(epoch:UInt64,interrupted:Bool)->Bool {
        guard interrupted,reportedEpoch != epoch else{return false}
        reportedEpoch=epoch;return true
    }
}

struct KleptonTeleportIntent {
    enum Phase {case neutralRequired,ready,holding,aiming}
    enum Event: String { case none, began, committed, cancelled }
    enum Cancellation: String,CaseIterable {
        case trackingLost, staleObservation, invalidClock, contextChanged
        case gestureUnavailable, gestureInterrupted, competingInteraction
        case explicitCancel, shortAim, invalidTarget, engineInterrupted
    }
    struct Output {
        var aiming: Bool
        var event: Event = .none
        var cancellation: Cancellation?
        var targetToken: UInt64?
        var phase:Phase = .neutralRequired
        var holdProgress:Float = 0
        // Even after a local commit, a subsequent loss/context change must
        // revoke a release that the slower game thread has not consumed yet.
        var nativePhase:Int32 {cancellation != nil || event == .cancelled ? 3:event == .committed ? 2:aiming ? 1:0}
    }
    private var previousTime: Double?
    private var previousObservation: Double?
    private var invalidatedAt: Double?
    private var invalidatedReason: Cancellation?
    private var owner: Int?
    private var context: UInt64?
    private var authority:KleptonTeleportObservation.DestinationAuthority?
    private var neutralSince: Double?
    private var pressSince: Double?
    private var aimSince: Double?
    private var releaseSince: Double?
    private var releaseTarget: UInt64?
    private var armed = false
    private var nativeRequestPending = false

    // Once aim has been deliberately established, unused ring/little fingers
    // may relax without surrendering it. This grants no tracking/room grace.
    var hasActiveAim:Bool {aimSince != nil}

    private func feedbackOutput()->Output {
        if aimSince != nil {return .init(aiming:true,phase:.aiming)}
        let progress=pressSince.map{Float(max(0,min(1,((previousObservation ?? $0)-$0)/0.08)))} ?? 0
        return .init(aiming:false,phase:pressSince != nil ? .holding:armed ? .ready:.neutralRequired,holdProgress:progress)
    }

    private mutating func cancel(_ reason: Cancellation,observedAt:Double?=nil) -> Output {
        let wasAiming = aimSince != nil
        // A measured pointing change belongs to the observation clock. Using
        // render time discards subsequent valid neutral samples when tracking
        // is delayed. External resets/loss retain the stricter render fence.
        let cutoff = max(observedAt ?? previousTime ?? -.infinity, previousObservation ?? -.infinity)
        if cutoff.isFinite { invalidatedAt = max(invalidatedAt ?? -.infinity, cutoff) }
        invalidatedReason = reason
        nativeRequestPending = false
        neutralSince = nil; pressSince = nil; aimSince = nil; releaseSince = nil; releaseTarget = nil; armed = false
        return .init(aiming: false, event: wasAiming ? .cancelled : .none, cancellation: reason)
    }

    mutating func update(_ input: KleptonTeleportObservation) -> Output {
        guard input.time.isFinite, input.observedAt.isFinite else { return cancel(.invalidClock) }
        if let previousTime, input.time < previousTime || input.time - previousTime > 0.15 {
            self.previousTime = input.time; previousObservation = nil
            return cancel(.invalidClock)
        }
        previousTime = input.time
        if let authority,authority != input.destinationAuthority {
            self.authority=input.destinationAuthority;return cancel(.contextChanged)
        }
        authority=input.destinationAuthority
        guard (0...1).contains(input.hand) else { return cancel(.contextChanged) }
        if let owner, let context, owner != input.hand || context != input.context {
            self.owner = input.hand; self.context = input.context; previousObservation = nil
            return cancel(.contextChanged)
        }
        owner = input.hand; context = input.context
        if input.cancelRequested { return cancel(.explicitCancel) }
        if !input.tracked { return cancel(.trackingLost) }
        if input.engineInterrupted && nativeRequestPending {
            var output=cancel(.engineInterrupted)
            // A local commit clears aimSince before the slower game consumes
            // the release. Its rejection must still replace "requested".
            output.event = .cancelled
            return output
        }
        let age = input.time - input.observedAt
        if age < -0.02 { return cancel(.invalidClock) }
        if age > 0.1 { return cancel(.staleObservation) }
        if input.competingInteraction { return cancel(.competingInteraction) }
        if !input.pointing { return cancel(.gestureInterrupted,observedAt:input.observedAt) }
        guard let pinch = input.pinch, pinch.isFinite, (0...1).contains(pinch) else {
            return cancel(.gestureUnavailable)
        }
        if releaseSince != nil && input.destinationAuthority == .explicitToken
            && (!input.targetValid || input.targetToken != releaseTarget) {
            return cancel(.invalidTarget)
        }
        // A sample captured before cancellation cannot re-arm the next gesture.
        // Do not advance this barrier while waiting for a genuinely new sample.
        // After a deliberate commit, a duplicate is neutral; it must not revoke
        // the valid release waiting for the slower native game thread.
        if let invalidatedAt, input.observedAt <= invalidatedAt {
            return .init(aiming: false, cancellation: invalidatedReason)
        }
        if let previousObservation {
            if input.observedAt < previousObservation { return cancel(.invalidClock) }
            // Display frames cannot manufacture neutral, hold or release time.
            if input.observedAt == previousObservation { return feedbackOutput() }
        }
        previousObservation = input.observedAt
        if let started = aimSince {
            if pinch > 0.3 { releaseSince = nil; releaseTarget = nil; return feedbackOutput() }
            if input.observedAt - started < 0.12 { return cancel(.shortAim) }
            if input.destinationAuthority == .explicitToken && (!input.targetValid || input.targetToken == nil) {
                return cancel(.invalidTarget)
            }
            let target=input.destinationAuthority == .explicitToken ? input.targetToken:nil
            if releaseSince == nil { releaseSince = input.observedAt; releaseTarget = target }
            if input.observedAt - releaseSince! >= 0.035 {
                _ = cancel(.explicitCancel) // Clear ownership of the gesture.
                invalidatedReason = nil
                nativeRequestPending = input.destinationAuthority == .nativeEngine
                return .init(aiming: false, event: .committed, targetToken: target)
            }
            return feedbackOutput()
        }
        if pinch <= 0.3 {
            pressSince = nil
            if neutralSince == nil { neutralSince = input.observedAt }
            if input.observedAt - neutralSince! >= 0.05 { armed = true }
        } else {
            neutralSince = nil
            if armed && pinch >= 0.8 {
                if pressSince == nil { pressSince = input.observedAt }
                if input.observedAt - pressSince! >= 0.08 {
                    aimSince = input.observedAt; releaseSince = nil
                    nativeRequestPending = input.destinationAuthority == .nativeEngine
                    return .init(aiming: true, event: .began,phase:.aiming)
                }
            } else { pressSince = nil }
        }
        return feedbackOutput()
    }
}
