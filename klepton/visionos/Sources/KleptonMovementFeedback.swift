import Foundation

// These describe our input state, never Alyx destination validity or arrival.
enum KleptonMovementCue:Int,CaseIterable {
    case quiet,setup,starting,startFailed,findRoom,positionLost,boundaryUnavailable,stepInside,showHands,openHand,ready,hold,aim,requested,cancelled,paused,teleportHandLost,magazineSeated,roundChambered,chamberEmpty,roomFloorMissing,roomSpaceMissing,roomDisplayUnavailable,showFingers,gamePreparing,chooseTeleportMode
    case teleportPointerBent,teleportTimingLost,teleportEngineInterrupted,teleportPostureLost,teleportShortAim,teleportContextChanged
    case teleportRetryHelp
    var title:String {
        switch self {
        case .quiet:return ""
        case .setup:return "Set up your play area"
        case .starting:return "Starting room tracking"
        case .startFailed:return "Tracking could not start"
        case .findRoom:return "Learning your room"
        case .positionLost:return "Position tracking is unavailable"
        case .boundaryUnavailable:return "Room awareness is unavailable"
        case .roomDisplayUnavailable:return "Room warnings cannot be displayed"
        case .roomFloorMissing:return "Look gently toward the floor"
        case .roomSpaceMissing:return "Clear floor is not confirmed yet"
        case .stepInside:return "Give yourself some clear space"
        case .showHands:return "Bring both hands into view"
        case .showFingers:return "Keep your fingers in view"
        case .gamePreparing:return "Waiting for the game"
        case .chooseTeleportMode:return "Choose Blink or Shift in Alyx"
        case .openHand:return "Open thumb and middle finger"
        case .ready:return "Point, then pinch thumb to middle"
        case .hold:return "Hold briefly to aim"
        case .aim:return "Aim, then release to teleport"
        case .requested:return "Teleport requested"
        case .cancelled:return "Cancelled — open your hand"
        case .paused:return "Game view paused"
        case .teleportHandLost:return "Teleport cancelled: hand tracking lost"
        case .magazineSeated:return "Magazine seated"
        case .roundChambered:return "Round chambered"
        case .chamberEmpty:return "Chamber is empty"
        case .teleportPointerBent:return "Teleport stopped: pointing changed"
        case .teleportTimingLost:return "Teleport stopped: tracking paused"
        case .teleportEngineInterrupted:return "Teleport interrupted by the game"
        case .teleportPostureLost:return "Teleport stopped: hand posture changed"
        case .teleportShortAim:return "Hold the aim a little longer"
        case .teleportContextChanged:return "Teleport reset after tracking changed"
        case .teleportRetryHelp:return "A few teleport attempts were interrupted"
        }
    }
    var detail:String {
        switch self {
        case .setup:return "Use Room setup in the launcher before point-to-teleport."
        case .starting,.findRoom:return "Look around naturally while your surroundings are mapped. No boundary drawing is needed."
        case .startFailed:return "Check tracking permissions in Settings, then close and reopen the app."
        case .positionLost:return "Keep still in your clear area and look around in good light."
        case .paused:return "Keep still while the game view resumes. If you left it, return to the game."
        case .boundaryUnavailable:return "Check World Sensing access in Settings and reopen the app, or continue with system protections only."
        case .roomDisplayUnavailable:return "Try reopening the game, or continue with system protections only."
        case .roomFloorMissing:return "Stay in place and look at the exposed floor around you in good light. Room awareness will keep trying automatically."
        case .roomSpaceMissing:return "Your room is visible. Look around the open floor near you, keeping away from furniture. There is nothing to draw or save."
        case .stepInside:return "Your surroundings are visible. Move away from nearby surfaces, then open your hands."
        case .showHands:return "Keep your hands comfortably in front of you."
        case .showFingers:return "Bring your hands comfortably in front of you while tracking recovers."
        case .gamePreparing:return "Let Alyx finish loading, or continue to its menu. Movement becomes available in a level."
        case .chooseTeleportMode:return "Continue to the game, then choose Blink or Shift in Alyx’s movement settings for point-to-teleport."
        case .openHand:return "Point your other index finger and separate thumb from middle finger to rearm."
        case .ready,.hold:return "Keep pointing with your index finger. You can keep your grip; bend your index finger to cancel."
        case .aim:return "Use Alyx’s arc to choose a destination. Bend your index finger to cancel."
        case .requested:return "Alyx decides whether the destination is valid and whether to move."
        case .cancelled:return "Open thumb and middle finger before aiming again."
        case .teleportHandLost:return "Bring your pointing hand back into view, then open thumb and middle finger to rearm."
        case .magazineSeated:return "If the chamber is empty, pinch thumb to middle on your gun hand to release the slide."
        case .roundChambered:return "Alyx confirmed a round in the chamber. To fire, keep your thumb up, bend your pointer finger inward, then straighten it again."
        case .chamberEmpty:return "To eject a used magazine, pinch thumb to ring finger on your gun hand. Seat a new magazine, then pinch thumb to middle finger to release the slide."
        case .teleportPointerBent:return "Keep your pointing finger straight while opening thumb and middle finger to travel. Bending the pointing finger cancels."
        case .teleportTimingLost:return "Fresh tracking is needed. Separate thumb and middle finger, then aim again."
        case .teleportEngineInterrupted:return "The game did not keep this aim active. Separate thumb and middle finger before trying again."
        case .teleportPostureLost:return "Keep your pointing hand visible. Separate thumb and middle finger before aiming again."
        case .teleportShortAim:return "Wait for the arc, keep pointing, then separate thumb and middle finger."
        case .teleportContextChanged:return "Let tracking settle, then separate thumb and middle finger before aiming again."
        case .teleportRetryHelp:return "Keep the pointing hand visible. Open thumb and middle finger, then pinch again to aim."
        case .quiet:return ""
        }
    }
    // Short in-game instructions. The launcher's longer detail text is not
    // visible inside the immersive game. Keep event gating and control mapping
    // separate: these lines neither confirm a new game state nor issue input.
    var hudLines:[String] {
        switch self {
        case .chooseTeleportMode:return ["In Alyx’s movement settings, choose", "Blink or Shift for point-to-teleport."]
        case .ready:return ["Other hand: keep your pointer finger straight.", "Pinch thumb + middle, then separate to travel."]
        case .hold:return ["Keep pointing while thumb and middle touch.", "Wait for the arc, then separate to travel."]
        case .openHand:return ["Other hand: separate thumb and middle to reset.", "Keep the pointer straight before pinching again."]
        case .magazineSeated:return ["Gun hand: open, then pinch thumb to middle", "to release the slide."]
        case .roundChambered:return ["Thumb up. Curl your pointer finger to fire.", "Straighten the pointer to release the trigger."]
        case .chamberEmpty:return ["Need ammo? Gun-hand thumb + ring ejects the magazine.", "After loading, thumb + middle releases the slide."]
        case .teleportPointerBent:return ["Keep pointing while opening thumb and middle.", "Bending the pointing finger cancels."]
        case .teleportTimingLost:return ["Fresh tracking is needed.", "Open thumb and middle finger, then aim again."]
        case .teleportEngineInterrupted:return ["The game interrupted this aim.", "Open thumb and middle finger, then try again."]
        case .teleportPostureLost:return ["Keep the pointing hand visible.", "Open thumb and middle finger, then aim again."]
        case .teleportShortAim:return ["Wait for the arc while keeping your finger pointed.", "Then separate thumb and middle finger."]
        case .teleportContextChanged:return ["Let tracking settle.", "Open thumb and middle finger, then aim again."]
        case .positionLost:return ["Keep still in your clear area.", "Look around in good light."]
        case .roomDisplayUnavailable:return ["Try reopening the game from the launcher.", "Or continue with system protections only."]
        case .paused:return ["Keep still while the game view resumes.", "If you left it, return to the game."]
        case .teleportHandLost:return ["Bring your pointing hand back into view.", "Open thumb and middle finger to rearm."]
        case .showFingers:return ["Keep your hands comfortably in front of you.", "Hand tracking will keep trying automatically."]
        case .cancelled:return ["Open thumb and middle finger", "before aiming again."]
        case .aim:return ["Use Alyx’s arc to choose a destination.", "Bend your pointing index finger to cancel."]
        case .teleportRetryHelp:return ["Keep your pointing hand visible; open thumb + middle.", "Then pinch, wait for the arc, and separate to travel."]
        default:return []
        }
    }

    // Miniature demonstrations explain the expected gesture. They never use
    // live hand poses, drive inputs, or certify a weapon/destination state.
    var gesturePreview:KleptonGesturePreviewKind {
        switch self {
        case .roundChambered:return .fire
        case .magazineSeated:return .slideRelease
        case .chamberEmpty:return .magazineEject
        case .ready,.hold,.aim,.openHand,.teleportShortAim,.teleportPointerBent,.cancelled,.teleportRetryHelp:return .teleport
        default:return .none
        }
    }
    // These communicate a current physical-space or application problem, not
    // an unsolicited gesture lesson. Routine hand visibility belongs to the
    // launcher/readiness view; resting an unused hand must not nag in-game.
    var requiresImmediateHUD:Bool {
        switch self {
        case .setup,.starting,.startFailed,.findRoom,.positionLost,.boundaryUnavailable,
             .stepInside,.paused,.roomFloorMissing,.roomSpaceMissing,.roomDisplayUnavailable,
             .gamePreparing,.chooseTeleportMode:return true
        default:return false
        }
    }
}

// An optional, one-shot example. No action event is inferred from missing
// telemetry. The renderer fades this presentation only, never room warnings.
struct KleptonHUDHelp {
    let cue:KleptonMovementCue
    let beganAt:Double
    static let duration=2.8,fadeDuration=0.7
    func opacity(at time:Double)->Float {
        guard time.isFinite,beganAt.isFinite,time>=beganAt else{return 0}
        return Float(max(0,min(1,(Self.duration-(time-beganAt))/Self.fadeDuration)))
    }
}

struct KleptonHUDTroublePolicy {
    static let failureWindow=15.0,cooldown=45.0,maximumExamples=2
    private var context:UInt64?
    private var hand:Int?
    private var attemptStarted=false
    private var failures=0
    private var firstFailure:Double?
    private var failureReason:KleptonTeleportIntent.Cancellation?
    private var active:KleptonHUDHelp?
    private var examples=0
    private var nextAllowed = -Double.infinity

    // A render pause drops transient evidence without replenishing the user's
    // example budget or cooldown. Only a real room/hand-role change resets it.
    mutating func suspend() {attemptStarted=false;failures=0;firstFailure=nil;failureReason=nil;active=nil}
    mutating func update(intent:KleptonTeleportIntent.Output?,at time:Double,context:UInt64,
                         hand:Int,enabled:Bool,physicalReady:Bool,canShow:Bool)->KleptonHUDHelp? {
        guard time.isFinite else{suspend();return nil}
        if self.context != context || self.hand != hand {
            self = .init();self.context=context;self.hand=hand
        }
        guard enabled,physicalReady else{suspend();return nil}
        if let active,active.opacity(at:time)<=0 {self.active=nil}
        if firstFailure.map({time<$0 || time-$0>Self.failureWindow}) == true {
            failures=0;firstFailure=nil;failureReason=nil
        }
        if intent?.event == .committed {
            // A fresh accepted input ends the lesson; this is not a claim that
            // Alyx moved the player or accepted a particular destination.
            suspend();return nil
        }
        if intent?.cancellation==nil && (intent?.phase == .holding || intent?.aiming == true || intent?.event == .began) {
            attemptStarted=true;active=nil;return nil
        }
        if intent?.event == .cancelled {
            // Consume one observed attempt only. Repeated cancelled outputs,
            // render frames and receipt counters cannot manufacture attempts.
            let distinctAttempt=attemptStarted;attemptStarted=false
            if distinctAttempt,let reason=intent?.cancellation {
                switch reason {
                case .trackingLost,.staleObservation,.invalidClock,.gestureUnavailable,.shortAim,.engineInterrupted:
                    if failureReason != reason {failures=0;firstFailure=time;failureReason=reason}
                    if firstFailure==nil {firstFailure=time}
                    failures += 1
                default:
                    // Pointing-finger bends, explicit cancels and competing
                    // interactions can be deliberate. Do not call them misses.
                    break
                }
            }
        }
        if failures>=3,active==nil,canShow,time>=nextAllowed,examples<Self.maximumExamples {
            let cue:KleptonMovementCue=failureReason == .shortAim ? .teleportShortAim:.teleportRetryHelp
            active = .init(cue:cue,beganAt:time);examples+=1;nextAllowed=time+Self.cooldown
            failures=0;firstFailure=nil;failureReason=nil
        }
        guard canShow else{active=nil;return nil}
        return active
    }
}

struct KleptonMovementFrame {
    var cue:KleptonMovementCue = .starting
    var roomReady=false
    var roomRequired=true
    var handsVisible=0
    var handsReady=0
    var spaceReady=false
    var readyForGame=false
    var progress:Float=0
    var time:Double=0
    var gesturePreviewHand:KleptonGesturePreviewHand = .right
    var hudHelp:KleptonHUDHelp?
    var hudCue:KleptonMovementCue {
        if cue.requiresImmediateHUD {return cue}
        guard let hudHelp,hudHelp.opacity(at:time)>0 else{return .quiet}
        return hudHelp.cue
    }
    var hudOpacity:Float {cue.requiresImmediateHUD ? 1:hudHelp?.opacity(at:time) ?? 0}
    mutating func applyGameplayEvent(_ event:Int,observedAt:Double,now:Double) {
        // Tracking, boundary and teleport cues take precedence. These labels
        // describe a recent event, not a promise about the current weapon state.
        guard spaceReady,now.isFinite,observedAt.isFinite,
              now>=observedAt,now-observedAt<=2.5 else{return}
        // Confirmed normal gameplay ends a help presentation. Successful
        // loading/chambering must never teach a gesture uninvited in the HUD.
        if event==2 || event==3 {hudHelp=nil}
        guard cue == .quiet else{return}
        switch event {
        case 2:cue = .magazineSeated
        case 3:cue = .roundChambered
        case 4:cue = .chamberEmpty
        default:break
        }
    }
}

struct KleptonMovementFeedback {
    private var trouble=KleptonHUDTroublePolicy()
    private var terminal:(cue:KleptonMovementCue,until:Double)?
    private var lastTime:Double?
    private var readySince:Double?
    private var missingHandsSince:Double?
    private var hadReadyHands=false
    // Mode/engine availability changes clear readiness and current lessons,
    // but are not a new physical room or hand role. Preserve the anti-nagging
    // budget across those interruptions; only the policy's context check may
    // grant a new budget.
    mutating func resetTransientPresentation() {
        let policy=trouble
        self = .init()
        trouble=policy
        trouble.suspend()
    }
    // Optional hook for a positively recognized action edge in the existing
    // input path. It dismisses help only and must never be called to invent a
    // successful shot, catch or game interaction from missing telemetry.
    mutating func dismissHUDHelp() {trouble.suspend()}
    mutating func observeGameplayEvent(_ event:Int,observedAt:Double,now:Double) {
        guard (event==2 || event==3),now.isFinite,observedAt.isFinite,
              now>=observedAt,now-observedAt<=2.5 else{return}
        dismissHUDHelp()
    }
    mutating func update(room:KleptonRoomState.Availability,guardAllows:Bool,
                         hands:Int,teleportEnabled:Bool,claimsGesture:Bool,
                         intent:KleptonTeleportIntent.Output?,at time:Double,positionalTrackingReady:Bool=true,handsReady:Int?=nil,engineReady:Bool=true,gameMovementMode:Int=1,
                         feedbackContext:UInt64=0,interactionHand:Int=0)->KleptonMovementFrame {
        guard time.isFinite else {resetTransientPresentation();return .init(cue:.paused)}
        if lastTime.map({time<$0 || time-$0>0.2}) == true {
            resetTransientPresentation()
        }
        lastTime=time
        let roomReady=room == .available || (room == .notConfigured && !teleportEnabled)
        let physicalReady=positionalTrackingReady && roomReady && (room == .notConfigured || guardAllows)
        let readyHands=handsReady ?? hands
        let completeHands=hands==2 && readyHands==2
        if completeHands {missingHandsSince=nil}
        if !physicalReady {missingHandsSince=nil;hadReadyHands=false}
        let teleportModeReady=engineReady && (gameMovementMode==1 || gameMovementMode==2)
        var f=KleptonMovementFrame(roomReady:room == .available,roomRequired:room != .notConfigured || teleportEnabled,
                                  handsVisible:hands,handsReady:readyHands,spaceReady:physicalReady,readyForGame:physicalReady && completeHands && (!teleportEnabled || teleportModeReady),time:time)
        if !positionalTrackingReady {f.cue = .positionLost}
        else if room == .notConfigured && teleportEnabled {f.cue = .setup}
        else if room == .starting {f.cue = .starting}
        else if room == .positionUnavailable {f.cue = .positionLost}
        else if room == .rendererUnavailable {f.cue = .roomDisplayUnavailable}
        else if room == .scanUnavailable {f.cue = .boundaryUnavailable}
        else if room == .floorUnseen {f.cue = .roomFloorMissing}
        else if room == .clearSpaceUnavailable {f.cue = .roomSpaceMissing}
        else if room == .anchorUnavailable {f.cue = .findRoom}
        else if !physicalReady {f.cue = .stepInside}
        else if teleportEnabled && (!engineReady || !(1...4).contains(gameMovementMode)) {terminal=nil;readySince=nil;f.cue = .gamePreparing}
        else if teleportEnabled && !teleportModeReady {terminal=nil;readySince=nil;f.cue = .chooseTeleportMode}
        else {
            if completeHands {
                hadReadyHands=true
                if readySince==nil {readySince=time}
            } else {
                // A partial joint interruption should not replay the initial
                // teleport tutorial when the fingers return. Startup settling
                // still restarts via readyForGame in MovementStatus.
                if hands<2 {readySince=nil}
                if missingHandsSince==nil {missingHandsSince=time}
            }
            // Intent is from the current tracked pointing hand. Losing the
            // unused hand must not hide valid aim/hold/request feedback. This
            // does not change input or the two-hand startup readiness above.
            let visibleIntent=teleportEnabled && hands>0 && intent?.cancellation==nil
            if visibleIntent && (intent?.phase == .holding || intent?.aiming == true) {terminal=nil}
            if intent?.cancellation != nil && terminal?.cue == .requested {terminal=nil}
            if visibleIntent && intent?.event == .committed {terminal=(.requested,time+0.7)}
            if teleportEnabled && intent?.event == .cancelled {
                let cue:KleptonMovementCue
                switch intent?.cancellation {
                case .trackingLost:cue = .teleportHandLost
                case .staleObservation,.invalidClock:cue = .teleportTimingLost
                case .gestureInterrupted:cue = .teleportPointerBent
                case .gestureUnavailable,.competingInteraction:cue = .teleportPostureLost
                case .engineInterrupted:cue = .teleportEngineInterrupted
                case .shortAim:cue = .teleportShortAim
                case .contextChanged:cue = .teleportContextChanged
                default:cue = .cancelled
                }
                // A short illustrated sequence needs time to be read. Fresh
                // holding/aiming and physical warnings still replace it at once.
                terminal=(cue,time+(cue.gesturePreview == .none ? 0.9:2.5))
            }
            // Zero tracked hands cannot advertise an aim or travel request.
            // Only an actual cancellation event keeps the hand-loss reason.
            if !teleportEnabled || (hands==0 && terminal?.cue != .teleportHandLost) {terminal=nil}
            if let terminal,time<terminal.until {f.cue=terminal.cue;return applyHUDPolicy(f,intent:intent,enabled:teleportEnabled,context:feedbackContext,hand:interactionHand)}
            if visibleIntent && intent?.aiming == true {f.cue = .aim}
            else if visibleIntent && intent?.phase == .holding {f.cue = .hold;f.progress=intent?.holdProgress ?? 0}
            else if visibleIntent && claimsGesture && intent?.phase == .neutralRequired {f.cue = .openHand}
            else if !completeHands {
                // Brief visual grace never delays input cancellation.
                f.cue=hadReadyHands && time-missingHandsSince!<0.25 ? .quiet:hands<2 ? .showHands:.showFingers
            }
            else if teleportEnabled && time-(readySince ?? time)<3 {f.cue = .ready}
            else {f.cue = .quiet}
            return applyHUDPolicy(f,intent:intent,enabled:teleportEnabled,context:feedbackContext,hand:interactionHand)
        }
        // Loss overrides terminal feedback immediately; an old "requested"
        // message must never survive a room/session interruption.
        terminal=nil;readySince=nil;return applyHUDPolicy(f,intent:intent,enabled:teleportEnabled,context:feedbackContext,hand:interactionHand)
    }
    private mutating func applyHUDPolicy(_ frame:KleptonMovementFrame,intent:KleptonTeleportIntent.Output?,enabled:Bool,context:UInt64,hand:Int)->KleptonMovementFrame {
        var frame=frame
        frame.hudHelp=trouble.update(intent:intent,at:frame.time,context:context,hand:hand,enabled:enabled,
            physicalReady:frame.spaceReady && !frame.cue.requiresImmediateHUD,
            canShow:frame.handsVisible>0 && frame.handsReady>0 && !frame.cue.requiresImmediateHUD)
        return frame
    }
}
