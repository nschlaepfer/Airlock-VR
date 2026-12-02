import Foundation
import simd
@main enum MovementFeedbackTests {
    static var n=0
    static func check(_ ok:Bool,_ why:String){n+=1;if !ok{fatalError(why)}}
    static func main() {
        var m=KleptonMovementFeedback(),t=1.0
        func frame(_ room:KleptonRoomState.Availability = .available,_ guardAllows:Bool=true,_ hands:Int=2,_ intent:KleptonTeleportIntent.Output?=nil,_ claims:Bool=false)->KleptonMovementFrame {
            t+=0.02;return m.update(room:room,guardAllows:guardAllows,hands:hands,teleportEnabled:true,claimsGesture:claims,intent:intent,at:t)
        }
        check(frame(.notConfigured).cue == .setup,"missing setup is actionable")
        check(frame(.starting).cue == .starting,"starting provider is not ready")
        check(frame(.anchorUnavailable).cue == .findRoom,"saved UUID alone cannot claim located room")
        check(frame(.rendererUnavailable).cue == .roomDisplayUnavailable,"warning-renderer failure has a graphics-specific explanation")
        check(frame(.positionUnavailable).cue == .positionLost,"orientation-only is not position ready")
        check(frame(.available,false).cue == .stepInside,"boundary state takes priority")
        check(frame(.available,true,1).cue == .showHands,"one hand cannot claim both ready")
        check(frame().readyForGame,"tracked room and both hands can be ready")
        var preparing=KleptonMovementFeedback()
        let pending=preparing.update(room:.available,guardAllows:true,hands:2,teleportEnabled:true,
            claimsGesture:false,intent:nil,at:1,engineReady:false)
        check(pending.cue == .gamePreparing && !pending.readyForGame,"physical tracking cannot claim engine teleport readiness")
        let qualified=preparing.update(room:.available,guardAllows:true,hands:2,teleportEnabled:true,
            claimsGesture:false,intent:nil,at:1.02,engineReady:true)
        check(qualified.cue == .ready && qualified.readyForGame,"qualified engine route clears preparation guidance")
        let roomLost=preparing.update(room:.positionUnavailable,guardAllows:true,hands:2,teleportEnabled:true,
            claimsGesture:false,intent:nil,at:1.04,engineReady:false)
        check(roomLost.cue == .positionLost,"physical recovery instruction outranks engine preparation")
        for mode in [3,4] {
            let wrongMode=preparing.update(room:.available,guardAllows:true,hands:2,teleportEnabled:true,
                claimsGesture:true,intent:.init(aiming:false,event:.committed),at:1.1,gameMovementMode:mode)
            check(wrongMode.cue == .chooseTeleportMode && !wrongMode.readyForGame,"continuous mode cannot claim point travel readiness or a request")
            check(wrongMode.spaceReady,"mode selection must still allow entering Alyx to change settings")
            let recovered=preparing.update(room:.available,guardAllows:true,hands:2,teleportEnabled:true,
                claimsGesture:false,intent:nil,at:1.12,gameMovementMode:2)
            check(recovered.cue == .ready && recovered.readyForGame,"choosing Shift restores readiness without resurrecting a stale request")
        }
        let unknownMode=preparing.update(room:.available,guardAllows:true,hands:2,teleportEnabled:true,
            claimsGesture:false,intent:nil,at:1.14,gameMovementMode:0)
        check(unknownMode.cue == .gamePreparing && !unknownMode.readyForGame,"missing mode observation does not invent a chosen continuous mode")
        let brief=frame(.available,true,1)
        check(brief.cue == .quiet && !brief.readyForGame,"brief hand loss suppresses visual nagging but immediately removes readiness")
        for _ in 0..<13 {_=frame(.available,true,1)}
        check(frame(.available,true,1).cue == .showHands,"sustained hand loss explains recovery")
        _=frame()
        check(frame(.available,true,2,.init(aiming:false),true).cue == .openHand,"held but unarmed gesture tells user how to rearm")
        let hold=frame(.available,true,2,.init(aiming:false,phase:.holding,holdProgress:0.4),true)
        check(hold.cue == .hold && hold.progress==0.4,"hold cue reports actual state-machine progress")
        check(frame(.available,true,2,.init(aiming:true,phase:.aiming)).cue == .aim,"aim never claims destination validity")
        check(frame(.available,true,2,.init(aiming:false,event:.committed)).cue == .requested,"commit is a request, not confirmed travel")
        check(frame().cue == .requested,"terminal cue persists long enough to see")
        check(frame(.available,true,2,.init(aiming:false,cancellation:.contextChanged)).cue != .requested,"recenter revocation cannot leave a pending request cue")
        _=frame(.available,true,2,.init(aiming:false,event:.committed))
        check(frame(.positionUnavailable).cue == .positionLost,"loss immediately overrides a pending requested cue")
        check(frame().cue == .ready,"recovery cannot restore the old request cue")
        check(frame(.available,true,2,.init(aiming:false,event:.cancelled)).cue == .cancelled,"deliberate cancel shown")
        check(frame(.available,true,2,.init(aiming:true,phase:.aiming)).cue == .aim,"new aim replaces old cancel message")
        for (reason,cue) in [(KleptonTeleportIntent.Cancellation.gestureInterrupted,KleptonMovementCue.teleportPointerBent),
                            (.staleObservation,.teleportTimingLost),(.invalidClock,.teleportTimingLost),
                            (.engineInterrupted,.teleportEngineInterrupted),(.shortAim,.teleportShortAim),
                            (.gestureUnavailable,.teleportPostureLost),(.competingInteraction,.teleportPostureLost),
                            (.contextChanged,.teleportContextChanged)] {
            check(frame(.available,true,2,.init(aiming:false,event:.cancelled,cancellation:reason)).cue==cue,"cancellation cause is visible")
            check(frame(.available,false,2,nil).cue == .stepInside,"physical warning outranks cancellation explanation")
            check(frame().cue != cue,"recovered space cannot resurrect an old cancellation")
        }
        check(m.update(room:.available,guardAllows:true,hands:2,teleportEnabled:true,claimsGesture:false,intent:nil,at:.nan).readyForGame==false,"invalid clock cannot claim readiness")
        let store=KleptonMovementStatus.shared;store.begin(1)
        store.publish(.init(cue:.ready,roomReady:true,handsVisible:2,readyForGame:true,time:1),session:1)
        check(!store.startupReady(at:1.01),"ready must settle before window closes")
        for i in 1...8 {store.publish(.init(cue:.quiet,roomReady:true,handsVisible:2,readyForGame:true,time:1+Double(i)*0.1),session:1)}
        check(store.startupReady(at:1.8),"continuous valid samples allow startup")
        check(!store.startupReady(at:2.1) && store.snapshot(at:2.1).cue == .paused,"stale rendering cannot leave a ready cue")
        store.begin(2);store.publish(.init(cue:.aim,readyForGame:true,time:3),session:1);store.end(1)
        check(!store.startupReady(at:3) && store.snapshot(at:3).cue == .starting,"old session cannot overwrite or end current guidance")
        store.startFailed(1)
        check(store.snapshot(at:4).cue == .starting,"old start failure cannot overwrite current session")
        store.startFailed(2)
        check(store.snapshot(at:10).cue == .startFailed && !store.startupReady(at:10),"failed startup stays actionable without render callbacks")
        var g=KleptonTeleportIntent()
        var o=g.update(.init(time:1,observedAt:1,hand:0,pinch:0,destinationAuthority:.nativeEngine))
        check(o.phase == .neutralRequired,"feedback matches neutral dwell")
        o=g.update(.init(time:1.06,observedAt:1.06,hand:0,pinch:0,destinationAuthority:.nativeEngine))
        check(o.phase == .ready,"feedback matches armed neutral")
        _=g.update(.init(time:1.08,observedAt:1.08,hand:0,pinch:1,destinationAuthority:.nativeEngine))
        o=g.update(.init(time:1.12,observedAt:1.12,hand:0,pinch:1,destinationAuthority:.nativeEngine))
        check(o.phase == .holding && abs(o.holdProgress-0.5)<0.001,"feedback hold uses observed time")
        let duplicate=g.update(.init(time:1.14,observedAt:1.12,hand:0,pinch:1,destinationAuthority:.nativeEngine))
        check(duplicate.holdProgress==o.holdProgress,"render-only repeats cannot advance displayed dwell")
        // A tracked pointing hand can still aim when the other hand is at the
        // player's side. Startup readiness remains a separate two-hand check.
        var one=KleptonMovementFeedback(),oneTime=5.0
        func single(_ hands:Int,_ intent:KleptonTeleportIntent.Output?,_ claims:Bool=false,
                    _ room:KleptonRoomState.Availability = .available)->KleptonMovementFrame {
            oneTime+=0.02
            return one.update(room:room,guardAllows:true,hands:hands,teleportEnabled:true,
                claimsGesture:claims,intent:intent,at:oneTime)
        }
        let singleHold=single(1,.init(aiming:false,phase:.holding,holdProgress:0.5),true)
        check(singleHold.cue == .hold && singleHold.progress==0.5,"unused-hand occlusion must not hide valid hold feedback")
        check(!singleHold.readyForGame && singleHold.handsVisible==1,"visible intent does not invent two-hand startup readiness")
        check(single(1,.init(aiming:true,phase:.aiming)).cue == .aim,"unused-hand occlusion must not hide an active aim")
        check(single(1,.init(aiming:false,event:.committed)).cue == .requested,"one-hand request remains a request, not arrival")
        check(single(1,nil).cue == .requested,"request cue survives brief unused-hand occlusion")
        check(single(1,.init(aiming:false,cancellation:.trackingLost)).cue != .requested,"pointing-hand loss revokes an unconsumed request cue")
        check(single(1,.init(aiming:false,event:.cancelled,cancellation:.explicitCancel)).cue == .cancelled,"deliberate cancellation is visible with one hand")
        check(single(1,.init(aiming:true,phase:.aiming)).cue == .aim,"new valid aim replaces cancellation immediately")
        let lost=single(0,.init(aiming:false,event:.cancelled,cancellation:.trackingLost))
        check(lost.cue.title == "Teleport cancelled: hand tracking lost","losing the pointing hand explains why aiming stopped")
        check(!lost.readyForGame && lost.handsVisible==0,"cancellation message cannot manufacture tracked hands")
        check(single(0,.init(aiming:false,cancellation:.trackingLost)).cue == lost.cue,"tracking cancellation remains readable across subsequent loss frames")
        check(single(0,nil,false,.positionUnavailable).cue == .positionLost,"positional loss overrides even a hand-cancellation cue")
        check(single(2,nil).cue != lost.cue,"physical recovery cannot resurrect an old cancellation cue")
        check(single(1,.init(aiming:false,phase:.neutralRequired),true).cue == .openHand,"rearming instructions belong to the visible pointing hand")
        check(single(0,.init(aiming:true,phase:.aiming)).cue != .aim,"zero tracked hands cannot advertise an aim")
        oneTime+=1
        check(single(1,nil).cue == .showHands,"idle single-hand startup still gives the missing-hand instruction")
        for (event,expected) in [(2,KleptonMovementCue.magazineSeated),(3,.roundChambered),(4,.chamberEmpty)] {
            var f=KleptonMovementFrame(cue:.quiet,spaceReady:true)
            f.applyGameplayEvent(event,observedAt:10,now:10.1)
            check(f.cue==expected,"fresh confirmed game event produces the matching cue")
        }
        for (cue,kind) in [(KleptonMovementCue.magazineSeated,KleptonGesturePreviewKind.slideRelease),
                          (.roundChambered,.fire),(.chamberEmpty,.magazineEject),
                          (.ready,.teleport),(.aim,.teleport),(.teleportPointerBent,.teleport)] {
            check(cue.gesturePreview==kind,"gesture example must match the instruction's finger/action")
        }
        for cue in [KleptonMovementCue.quiet,.positionLost,.stepInside,.showHands,.showFingers,.teleportHandLost,.teleportTimingLost,.boundaryUnavailable,.paused] {
            check(cue.gesturePreview == .none,"tracking and physical-space warnings must not advertise an available gesture")
        }
        var illustrated=KleptonMovementFeedback()
        let illustratedStart=illustrated.update(room:.available,guardAllows:true,hands:2,teleportEnabled:true,
            claimsGesture:false,intent:.init(aiming:false,event:.cancelled,cancellation:.gestureInterrupted),at:1)
        check(illustratedStart.cue == .teleportPointerBent,"illustrated recovery starts on an actual cancellation")
        var illustratedNext=illustratedStart
        for i in 1...12 {illustratedNext=illustrated.update(room:.available,guardAllows:true,hands:2,teleportEnabled:true,
            claimsGesture:false,intent:nil,at:1+Double(i)*0.1)}
        check(illustratedNext.cue == .teleportPointerBent,"example remains long enough to see its motion")
        illustratedNext=illustrated.update(room:.available,guardAllows:true,hands:2,teleportEnabled:true,
            claimsGesture:true,intent:.init(aiming:false,phase:.holding,holdProgress:0.1),at:2.3)
        check(illustratedNext.cue == .hold,"new deliberate input immediately replaces the illustration")
        for cue in KleptonMovementCue.allCases where cue != .quiet {
            var f=KleptonMovementFrame(cue:cue,spaceReady:true)
            f.applyGameplayEvent(2,observedAt:10,now:10.1)
            check(f.cue==cue,"gameplay event cannot override tracking, movement, or existing feedback")
        }
        for (event,observed,now,space) in [(2,10.0,12.51,true),(2,10.1,10.0,true),(2,Double.nan,10,true),(2,10,Double.infinity,true),(2,10,10.1,false),(0,10,10.1,true),(99,10,10.1,true)] {
            var f=KleptonMovementFrame(cue:.quiet,spaceReady:space)
            f.applyGameplayEvent(event,observedAt:observed,now:now)
            check(f.cue == .quiet,"unavailable, invalid, old or unknown game events cannot invent a reload state")
        }
        check(frame(.scanUnavailable).cue == .boundaryUnavailable,"automatic scan failure is actionable")
        for (room,cue) in [(KleptonRoomState.Availability.floorUnseen,KleptonMovementCue.roomFloorMissing),(.clearSpaceUnavailable,.roomSpaceMissing),(.scanUnavailable,.boundaryUnavailable)] {
            let result=frame(room)
            check(result.cue==cue,"room-scan result selects the actionable instruction")
            check(!result.spaceReady && !result.readyForGame,"guidance cannot certify clear space")
            _=frame(.available,true,2,.init(aiming:false,event:.committed))
            check(frame(room).cue==cue,"scan loss overrides pending teleport feedback immediately")
            check(frame().cue != .requested,"scan recovery cannot resurrect a travel request")
        }
        print("\(n) movement feedback/readiness checks passed; no game arrival or physical quality claimed.")
    }
}
