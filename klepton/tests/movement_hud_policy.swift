import Foundation

@main enum MovementHUDPolicyTests {
    static var checks=0
    static func check(_ ok:Bool,_ why:String) {checks+=1;if !ok {fatalError(why)}}
    struct Driver {
        var policy=KleptonHUDTroublePolicy(),time=1.0,context:UInt64=1,hand=0
        mutating func tick(_ intent:KleptonTeleportIntent.Output?=nil,after:Double=0.05,show:Bool=true,physical:Bool=true,enabled:Bool=true)->KleptonHUDHelp? {
            time+=after
            return policy.update(intent:intent,at:time,context:context,hand:hand,enabled:enabled,physicalReady:physical,canShow:show)
        }
        mutating func attempt(_ reason:KleptonTeleportIntent.Cancellation = .shortAim,show:Bool=true)->KleptonHUDHelp? {
            _=tick(.init(aiming:false,phase:.holding),show:show)
            _=tick(.init(aiming:true,event:.began,phase:.aiming),show:show)
            return tick(.init(aiming:false,event:.cancelled,cancellation:reason),show:show)
        }
    }
    static func main() {
        var d=Driver()
        for _ in 0..<200 {check(d.tick()==nil,"absence of gameplay/input events never implies a failed action")}
        for cue in [KleptonMovementCue.ready,.hold,.aim,.openHand,.requested,.showHands,.showFingers,.magazineSeated,.roundChambered,.chamberEmpty,.cancelled,.teleportPointerBent] {
            let frame=KleptonMovementFrame(cue:cue,time:1)
            check(frame.hudCue == .quiet && frame.hudOpacity==0,"ordinary status must stay out of immersive HUD")
        }
        for event in [2,3,4] {
            var frame=KleptonMovementFrame(cue:.quiet,spaceReady:true,time:1)
            frame.applyGameplayEvent(event,observedAt:0.9,now:1)
            check(frame.cue != .quiet && frame.hudCue == .quiet,"logical gameplay event remains available without unsolicited tutorial")
        }
        for _ in 0..<200 {check(d.tick(.init(aiming:false,event:.cancelled,cancellation:.shortAim))==nil,"repeated cancel output without observed new attempt never counts")}
        check(d.attempt()==nil,"one interruption is not a lesson")
        check(d.attempt()==nil,"two interruptions are not a lesson")
        let help=d.attempt()!
        check(help.cue == .teleportShortAim && help.opacity(at:d.time)==1,"three distinct matching attempts show one bounded example")
        for _ in 0..<10 {
            let same=d.tick(.init(aiming:false,event:.cancelled,cancellation:.shortAim))
            check(same?.beganAt==help.beganAt,"persistent event cannot restart or extend example")
        }
        check(abs(help.opacity(at:help.beganAt+2.45)-0.5)<0.0001,"example fades smoothly at end")
        check(help.opacity(at:help.beganAt+2.8)==0 && help.opacity(at:help.beganAt-0.01)==0,"expiry and backward time cannot paint stale examples")
        check(help.opacity(at:.nan)==0,"invalid clock cannot paint")
        d.time=help.beganAt+2.8
        check(d.tick()==nil,"expired example disappears")
        for _ in 0..<3 {check(d.attempt()==nil,"cooldown prevents repeated interruptions from nagging")}
        d.time=help.beganAt+45
        check(d.tick()==nil,"old failures cannot reappear merely when cooldown ends")
        check(d.attempt()==nil && d.attempt()==nil,"new trouble must earn another example")
        let second=d.attempt()!
        check(second.beganAt>help.beganAt+45,"second example respects cooldown")
        d.time=second.beganAt+50
        for _ in 0..<9 {check(d.attempt()==nil,"two-example context budget prevents endless retrigger")}
        d.context+=1
        check(d.tick()==nil,"room context change clears prior evidence")
        check(d.attempt()==nil && d.attempt()==nil && d.attempt() != nil,"new room context has its own bounded evidence")
        d.hand=1
        check(d.tick()==nil,"hand role change stops old tutorial")
        check(d.attempt()==nil && d.attempt()==nil && d.attempt() != nil,"new role cannot inherit other hand's failure count")
        check(d.tick(.init(aiming:true,phase:.aiming))==nil,"new valid aim stops help immediately")
        check(d.tick()==nil,"dismissed example never resumes after action ends")

        for reason in [KleptonTeleportIntent.Cancellation.explicitCancel,.gestureInterrupted,.competingInteraction,.contextChanged,.invalidTarget] {
            var intentional=Driver()
            for _ in 0..<9 {check(intentional.attempt(reason)==nil,"intentional cancel or unclassified destination cannot be called a missed action")}
        }
        var mixed=Driver()
        check(mixed.attempt()==nil && mixed.attempt()==nil,"short-aim evidence starts small")
        check(mixed.attempt(.engineInterrupted)==nil && mixed.attempt(.engineInterrupted)==nil,"different failures do not pool into one diagnosis")
        check(mixed.attempt()==nil,"reason switch starts a new evidence streak")
        var success=Driver()
        _=success.attempt();_=success.attempt()
        check(success.tick(.init(aiming:false,event:.committed))==nil,"accepted teleport request clears the lesson without claiming travel")
        check(success.attempt()==nil && success.attempt()==nil,"successful request clears old failure count")
        _=success.attempt()
        check(success.tick(physical:false)==nil,"physical-space warning immediately preempts example")
        check(success.tick()==nil,"space recovery cannot resurrect old example")
        var loss=Driver()
        _=loss.attempt(.trackingLost,show:false);_=loss.attempt(.trackingLost,show:false)
        check(loss.attempt(.trackingLost,show:false)==nil,"never animate a required gesture while hands are unavailable")
        let recovery=loss.tick(show:true)
        check(recovery?.cue == .teleportRetryHelp,"confirmed repeated tracking interruptions can explain retry after hand recovery")
        check(loss.tick(enabled:false)==nil && loss.tick()==nil,"turning teleport off clears transient help")

        for cue in KleptonMovementCue.allCases where cue.requiresImmediateHUD {
            var frame=KleptonMovementFrame(cue:cue,time:8)
            frame.hudHelp = .init(cue:.teleportShortAim,beganAt:1)
            check(frame.hudCue==cue && frame.hudOpacity==1,"safety/status warning never inherits expired tutorial fade")
        }
        var feedback=KleptonMovementFeedback(),time=10.0
        func update(_ intent:KleptonTeleportIntent.Output?=nil,after:Double=0.05,context:UInt64=1,hand:Int=0)->KleptonMovementFrame {
            time+=after
            return feedback.update(room:.available,guardAllows:true,hands:2,teleportEnabled:true,claimsGesture:false,intent:intent,at:time,
                feedbackContext:context,interactionHand:hand)
        }
        for _ in 0..<3 {
            _=update(.init(aiming:true,phase:.aiming))
            _=update(.init(aiming:false,event:.cancelled,cancellation:.shortAim))
        }
        check(update().hudCue == .teleportShortAim,"frame path publishes a qualified helper")
        feedback.observeGameplayEvent(3,observedAt:time,now:time)
        check(update().hudCue == .quiet,"confirmed chambering dismisses internal policy, not just one frame")
        check(update(after:0.3).hudCue == .quiet,"render pause cannot revive helper")
        for _ in 0..<3 {
            _=update(.init(aiming:true,phase:.aiming))
            _=update(.init(aiming:false,event:.cancelled,cancellation:.shortAim))
        }
        check(update().hudCue == .quiet,"render pause must not replenish cooldown")
        check(update(context:2).hudCue == .quiet,"new physical context cannot inherit a helper")
        // Controllers can toggle engine/teleport availability without changing
        // physical room or role. Its reset must never replenish the UI budget.
        var modeFeedback=KleptonMovementFeedback(),modeTime=100.0
        func modeFrame(_ intent:KleptonTeleportIntent.Output?=nil,after:Double=0.05)->KleptonMovementFrame {
            modeTime+=after
            return modeFeedback.update(room:.available,guardAllows:true,hands:2,teleportEnabled:true,claimsGesture:false,
                intent:intent,at:modeTime,feedbackContext:7,interactionHand:1)
        }
        func modeAttempt()->KleptonMovementFrame {
            _=modeFrame(.init(aiming:true,phase:.aiming))
            return modeFrame(.init(aiming:false,event:.cancelled,cancellation:.shortAim))
        }
        _=modeAttempt();_=modeAttempt()
        check(modeAttempt().hudHelp != nil,"first qualified attempt group gets one example")
        modeFeedback.resetTransientPresentation()
        let modeResumed=modeFrame()
        check(modeResumed.cue == .ready && modeResumed.hudCue == .quiet,"availability reset clears logical terminal and visible lesson")
        for _ in 0..<3 {check(modeAttempt().hudHelp==nil,"availability reset cannot refill45-second cooldown")}
        _=modeFrame(after:46)
        _=modeAttempt();_=modeAttempt()
        check(modeAttempt().hudHelp != nil,"second earned example remains available after original cooldown")
        modeFeedback.resetTransientPresentation()
        _=modeFrame(after:46)
        for _ in 0..<6 {check(modeAttempt().hudHelp==nil,"availability reset cannot refill two-example context budget")}
        modeFeedback.resetTransientPresentation()
        check(modeFrame(.init(aiming:false,event:.cancelled,cancellation:.shortAim)).hudHelp==nil,"cancel retained across availability change cannot count as a new observed attempt")
        print("\(checks) passive HUD checks passed: quiet normal play, distinct failure evidence, fade, cooldown, finite budget, role/context reset and safety priority. No physical acceptance claimed.")
    }
}
