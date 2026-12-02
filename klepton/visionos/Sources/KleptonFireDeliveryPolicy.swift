// Publication policy only. Recognition, neutral arming and the native pulse
// lifetime remain with their existing owners; this helper never creates an edge.
enum KleptonFireDeliveryPolicy {
    struct Decision: Equatable {
        let opticalFire: Bool
        let invalidateHistory: Bool
    }

    // Controls are the post-arbitration actions, not discarded mapper proposals.
    // In particular, the caller's gun-posture-over-stick priority stays intact.
    // Call after final pose validation and action arbitration. `interrupted`
    // includes input epoch, hand role and mode changes, including a reset whose
    // next observation is reused. The caller must publish opticalFire=false
    // after invalidation so a stale held value cannot create a replacement edge.
    static func evaluate(fire: KleptonPewPew.Output, controls: KleptonGestureOutput,
                         enabled: Bool, poseReady: Bool, blocked: Bool,
                         reserved: Bool, interrupted: Bool) -> Decision {
        let cancel = Decision(opticalFire: false, invalidateHistory: true)
        let competing = controls.primary || controls.secondary || controls.menu
            || controls.stickTouched || controls.stickClick || controls.trigger >= 0.75
        guard enabled, poseReady, !blocked, !reserved, !interrupted, !competing else {
            return cancel
        }
        switch fire.gate {
        case .thumbBent, .thumbPalm, .thumbContact, .support, .thumbApproach:
            // A later ordinary posture rejection releases the level, but does
            // not erase an already admitted recent pull before the game polls.
            // No timestamp is renewed and no press is admitted by this case.
            guard !fire.pressed else { return cancel }
            return Decision(opticalFire: false, invalidateHistory: false)
        case .neutral, .ready, .dwell, .pressed:
            // Default output after a reset has no posture. A valid neutral
            // observation can have posture while it waits for its neutral dwell.
            guard fire.posture, fire.pressed == (fire.gate == .pressed) else { return cancel }
            return Decision(opticalFire: fire.pressed, invalidateHistory: false)
        default:
            // Missing/malformed geometry, tracking, freshness, clock and any
            // future unclassified rejection conservatively revoke history.
            return cancel
        }
    }
}
