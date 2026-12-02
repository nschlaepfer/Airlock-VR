import Foundation
import simd
@main enum RoomLifecycleTests {
    static var checks=0
    static func check(_ ok:Bool,_ why:String){checks+=1;if !ok{fatalError(why)}}
    static func main(){
        let id=UUID(),other=UUID(),identity=matrix_identity_float4x4
        do {
            var s=KleptonRoomState(anchorID:id)
            let old=s.begin(game:true,renderer:true,at:1)
            s.availability(provider:true,head:true,session:old,at:1.01)
            s.observe(id:id,matrix:identity,tracked:true,removed:false,at:1.02,session:old)
            check(s.area != nil,"fresh current-session anchor becomes available")
            let new=s.begin(game:true,renderer:true,at:2)
            s.availability(provider:true,head:true,session:new,at:2.01)
            s.observe(id:id,matrix:identity,tracked:true,removed:false,at:2.02,session:old)
            check(s.area==nil,"old provider cannot revive the new session")
            s.observe(id:other,matrix:identity,tracked:true,removed:false,at:2.03,session:new)
            check(s.area==nil,"unrelated anchor is ignored")
            s.observe(id:id,matrix:identity,tracked:true,removed:false,at:2.04,session:new)
            let revision=s.revision
            s.end(old);s.rendererReady(false,session:old)
            s.observe(id:id,matrix:identity,tracked:false,removed:true,at:2.05,session:old)
            check(s.area != nil && s.revision==revision,"old teardown cannot invalidate current tracking")
            s.observe(id:id,matrix:identity,tracked:false,removed:true,at:2.03,session:new)
            check(s.area != nil,"out-of-order removal cannot replace newer tracking")
            let beforeLoss=s.generation
            s.availability(provider:true,head:false,session:new,at:2.1)
            check(s.area==nil && s.generation>beforeLoss,"head tracking loss cancels context and hides area")
            s.availability(provider:true,head:true,session:new,at:2.2)
            check(s.area != nil,"stationary tracked anchor recovers after head-only loss")
            s.availability(provider:false,head:false,session:new,at:2.3)
            s.availability(provider:true,head:true,session:new,at:2.4)
            s.observe(id:id,matrix:identity,tracked:true,removed:false,at:2.25,session:new)
            check(s.area==nil,"queued pre-pause anchor cannot restore availability")
            s.observe(id:id,matrix:identity,tracked:true,removed:false,at:2.5,session:new)
            check(s.area != nil,"post-resume observation restores the area")
            let beforeRecenter=s.generation
            s.recenter(session:new)
            check(s.generation>beforeRecenter && s.area!.worldFromArea==identity,"virtual recenter cancels intent without moving physical area")
            let beforeDrift=s.generation
            for i in 1...3 {
                var m=identity;m[3].x=Float(i)*0.02
                s.observe(id:id,matrix:m,tracked:true,removed:false,at:2.5+Double(i)*0.02,session:new)
            }
            check(s.generation>beforeDrift,"small cumulative corrections must eventually cancel intent")
            let beforeRotation=s.generation
            let base=s.area!.worldFromArea
            for i in 1...3 {
                let rotation=simd_float4x4(simd_quatf(angle:Float(i)*0.02,axis:SIMD3(0,1,0)))
                s.observe(id:id,matrix:base*rotation,tracked:true,removed:false,at:2.6+Double(i)*0.02,session:new)
            }
            check(s.generation>beforeRotation,"small cumulative yaw corrections also cancel intent")
            s.rendererReady(false,session:new)
            check(s.area==nil,"failed renderer cannot advertise an available game boundary")
            s.rendererReady(true,session:new)
            check(s.area != nil,"renderer recovery retains the current tracked anchor")
            s.end(new)
            s.observe(id:id,matrix:identity,tracked:true,removed:false,at:3,session:new)
            check(s.area==nil,"ended session cannot revive itself")
        }
        for order in 0..<2 {
            var t=KleptonRoomSaveTransaction();t.begin(1);t.availability(true,token:1)
            check(t.request(id,token:1),"current available session can request save")
            if order==0 {t.acknowledge(id,token:1)}
            t.observe(id,tracked:true,removed:false,at:1,token:1)
            if order==1 {check(t.takeCommit(1)==nil,"tracked update alone cannot commit");t.acknowledge(id,token:1)}
            check(t.takeCommit(1)==id,"both successful signals commit")
            check(t.takeCommit(1)==nil,"save commits exactly once")
        }
        var t=KleptonRoomSaveTransaction();t.begin(1);t.availability(true,token:1);_=t.request(id,token:1)
        t.observe(id,tracked:true,removed:false,at:1,token:1)
        t.observe(id,tracked:false,removed:false,at:1.1,token:1);t.acknowledge(id,token:1)
        check(t.takeCommit(1)==nil,"late add completion cannot use superseded tracked state")
        t.observe(id,tracked:true,removed:false,at:1.05,token:1)
        check(t.takeCommit(1)==nil,"out-of-order tracked event cannot revive pending save")
        check(t.stop(1)==id,"cancel returns only the uncommitted owned anchor for cleanup")
        t.begin(2);t.availability(true,token:2);_=t.request(other,token:2)
        _=t.stop(1);t.acknowledge(other,token:1);t.observe(other,tracked:true,removed:false,at:2,token:1)
        check(t.isCurrent(2)&&t.takeCommit(2)==nil,"old completion or disappearance cannot stop/commit new setup")
        t.acknowledge(other,token:2);t.observe(other,tracked:true,removed:false,at:2.1,token:2)
        t.availability(false,token:2)
        check(t.takeCommit(2)==nil,"tracking unavailable at commit prevents save")
        check(t.abandon(2)==other,"failed save can be cleaned without ending the session")
        check(t.isCurrent(2),"tracking recovery can preview again in same setup")
        for signals in 0..<3 {
            // No callbacks, add-only, and tracked-only must all release the UI.
            var save=KleptonRoomSaveTransaction(),timer=KleptonRoomAnchorDeadline()
            save.begin(10);save.availability(true,token:10);_=save.request(id,token:10)
            timer.arm(id,session:10,at:5)
            if signals==1 {save.acknowledge(id,token:10)}
            if signals==2 {save.observe(id,tracked:true,removed:false,at:5.1,token:10)}
            check(save.takeCommit(10)==nil,"partial anchor results cannot save calibration")
            check(timer.expire(session:10,at:16.99)==nil,"normal anchor startup receives the full timeout window")
            let expired=timer.expire(session:10,at:17)
            check(expired==id,"every partial-result order has a bounded wait")
            if expired==save.pending {_=save.abandon(10)}
            check(save.pending==nil && save.isCurrent(10),"timeout releases only the pending request, not setup")
            check(timer.expire(session:10,at:18)==nil,"expired request cleans up exactly once")
            check(save.request(other,token:10),"retry can begin after timeout")
            timer.arm(other,session:10,at:18)
            save.acknowledge(id,token:10);save.observe(id,tracked:true,removed:false,at:18.1,token:10)
            check(save.pending==other && save.takeCommit(10)==nil,"late success cannot save or cancel the replacement request")
            timer.cancel(id,session:10)
            check(timer.expire(session:10,at:30)==other,"late cleanup cannot cancel the replacement deadline")
        }
        var timer=KleptonRoomAnchorDeadline();timer.arm(id,session:10,at:5)
        timer.cancel(id,session:9)
        check(timer.expire(session:9,at:40)==nil,"old session cannot expire a new request")
        check(timer.expire(session:10,at:17)==id,"old-session cleanup leaves the current deadline intact")
        timer.arm(id,session:10,at:5);timer.cancel(id,session:10)
        check(timer.expire(session:10,at:40)==nil,"success or deliberate cancel removes its deadline")
        for time in [Double.nan,Double.infinity,4.0] {
            timer.arm(id,session:10,at:5)
            check(timer.expire(session:10,at:time)==id,"invalid or reversed clock cannot leave a stuck request")
        }
        timer.arm(id,session:10,at:.nan)
        check(timer.expire(session:10,at:5)==id,"invalid start time fails closed")
        var cancelled=KleptonRoomSaveTransaction();cancelled.begin(11);cancelled.availability(true,token:11)
        _=cancelled.request(id,token:11);check(cancelled.abandon(11)==id,"cancel returns only the pending anchor")
        cancelled.acknowledge(id,token:11);cancelled.observe(id,tracked:true,removed:false,at:1,token:11)
        check(cancelled.takeCommit(11)==nil,"completion after cancel cannot overwrite saved calibration")
        var recovery=KleptonRoomState(anchorID:id)
        let session=recovery.begin(game:true,renderer:true,at:10)
        recovery.availability(provider:true,head:true,session:session,at:10.01)
        recovery.observe(id:id,matrix:identity,tracked:true,removed:false,at:2,session:session)
        check(recovery.area==nil,"old added-event time does not establish current tracking")
        let revision=recovery.revision
        check(!recovery.restoreCurrentSnapshot(id:id,matrix:identity,tracked:false,expectedRevision:revision,at:10.1,session:session),"untracked snapshot cannot locate the room")
        check(recovery.restoreCurrentSnapshot(id:id,matrix:identity,tracked:true,expectedRevision:revision,at:10.1,session:session),"current tracked snapshot recovers missed initial event")
        check(recovery.area != nil,"snapshot recovery makes saved area available")
        recovery.observe(id:id,matrix:identity,tracked:false,removed:false,at:10.05,session:session)
        check(recovery.area==nil,"snapshot query time cannot suppress queued tracking loss")
        check(!recovery.restoreCurrentSnapshot(id:id,matrix:identity,tracked:true,expectedRevision:revision,at:10.2,session:session),"snapshot begun before new loss cannot revive it")
        check(!recovery.restoreCurrentSnapshot(id:other,matrix:identity,tracked:true,expectedRevision:recovery.revision,at:10.2,session:session),"foreign anchor cannot replace saved room")
        let beforePause=recovery.revision
        recovery.availability(provider:false,head:false,session:session,at:10.3)
        recovery.availability(provider:true,head:true,session:session,at:10.4)
        check(!recovery.restoreCurrentSnapshot(id:id,matrix:identity,tracked:true,expectedRevision:beforePause,at:10.5,session:session),"provider interruption invalidates in-flight snapshot")
        check(recovery.restoreCurrentSnapshot(id:id,matrix:identity,tracked:true,expectedRevision:recovery.revision,at:10.5,session:session),"fresh snapshot restores after interruption")
        let next=recovery.begin(game:true,renderer:true,at:11);recovery.availability(provider:true,head:true,session:next,at:11.01)
        check(!recovery.restoreCurrentSnapshot(id:id,matrix:identity,tracked:true,expectedRevision:recovery.revision,at:11.1,session:session),"old session snapshot cannot restore new session")
        var auto=KleptonRoomState()
        let autoSession=auto.begin(game:true,renderer:true,at:20,automatic:true)
        check(auto.configured && auto.anchorID==nil,"automatic room starts without any saved anchor")
        auto.availability(provider:true,head:true,session:autoSession,at:20.1)
        let area=KleptonRoomArea(worldFromArea:identity,sideLength:3)!
        check(auto.installAutomaticArea(area,roomID:id,expectedGeneration:auto.generation,session:autoSession),"fresh automatic map accepted")
        let mapGeneration=auto.generation,mapRevision=auto.revision
        check(auto.area?.sideLength==3 && auto.availability == .available,"room-sized map becomes available")
        check(auto.installAutomaticArea(area,roomID:id,expectedGeneration:auto.generation,session:autoSession),"same-room geometry refinement accepted")
        check(auto.generation==mapGeneration && auto.revision>mapRevision,"ordinary geometry updates do not reset gestures")
        auto.observe(id:id,matrix:identity,tracked:false,removed:true,at:21,session:autoSession)
        check(auto.area != nil,"legacy anchor removal cannot replace automatic map")
        auto.availability(provider:true,head:false,session:autoSession,at:21)
        auto.availability(provider:true,head:true,session:autoSession,at:21.01)
        check(auto.area==nil,"even brief head loss requires a fresh room map")
        check(!auto.installAutomaticArea(area,roomID:id,expectedGeneration:mapGeneration,session:autoSession),"map built before head loss cannot recover the room")
        check(auto.installAutomaticArea(area,roomID:id,expectedGeneration:auto.generation,session:autoSession),"fresh map recovers head loss")
        let beforeAutoRecenter=auto.generation
        auto.recenter(session:autoSession)
        check(auto.area?.worldFromArea==identity && auto.generation>beforeAutoRecenter,"virtual recenter cancels intent without moving room geometry")
        check(!auto.installAutomaticArea(area,roomID:id,expectedGeneration:beforeAutoRecenter,session:autoSession),"in-flight pre-recenter map is rejected")
        let beforeRoomChange=auto.generation
        check(auto.installAutomaticArea(area,roomID:other,expectedGeneration:beforeRoomChange,session:autoSession),"new physical room accepted")
        check(auto.generation>beforeRoomChange,"changing physical rooms cancels pending intent")
        auto.invalidateAutomatic(unavailable:true,session:autoSession)
        check(auto.area==nil && auto.availability == .scanUnavailable,"permission/provider failure removes the map")
        let invalidGeneration=auto.generation
        auto.invalidateAutomatic(unavailable:true,session:autoSession)
        check(auto.generation==invalidGeneration,"unchanged unavailable status does not churn context")
        auto.availability(provider:false,head:false,session:autoSession,at:22)
        check(!auto.installAutomaticArea(area,roomID:id,expectedGeneration:auto.generation,session:autoSession),"stopped provider cannot install a map")
        let replacement=auto.begin(game:true,renderer:true,at:23,automatic:true)
        auto.availability(provider:true,head:true,session:replacement,at:23.1)
        check(!auto.installAutomaticArea(area,roomID:id,expectedGeneration:auto.generation,session:autoSession),"old scanner session cannot replace the current room")
        auto.disableRoomForGame()
        check(!auto.configured && !auto.installAutomaticArea(area,roomID:id,expectedGeneration:auto.generation,session:replacement),"explicit session optout cannot be reversed by an asynchronous scan")
        var diagnostic=KleptonRoomState()
        let diagnosticsSession=diagnostic.begin(game:true,renderer:true,at:30,automatic:true)
        diagnostic.availability(provider:true,head:true,session:diagnosticsSession,at:30.1)
        for (reason,issue) in [("floor_unseen",KleptonRoomScanIssue.floorUnseen),("clear_space_unavailable",.clearSpaceUnavailable),("geometry_format",.unavailable),("classification_format",.unavailable),("invalid_geometry",.unavailable),("geometry_budget",.unavailable),("future_unknown_error",.unavailable)] {
            check(KleptonRoomScanIssue.diagnostic(reason)==issue,"hard scan errors must not be mistaken for ordinary learning")
            diagnostic.invalidateAutomatic(unavailable:issue == .unavailable,issue:issue,session:diagnosticsSession)
            check(diagnostic.availability==issue.availability && diagnostic.area==nil,"failed scan exposes matching guidance without an available map")
            let generation=diagnostic.generation
            diagnostic.invalidateAutomatic(unavailable:issue == .unavailable,issue:issue,session:diagnosticsSession)
            check(diagnostic.generation==generation,"unchanged scan failure cannot repeatedly reset the context")
            diagnostic.invalidateAutomatic(unavailable:false,issue:.learning,session:diagnosticsSession-1)
            check(diagnostic.availability==issue.availability,"old scanner cannot clear the current failure")
            check(diagnostic.installAutomaticArea(area,roomID:id,expectedGeneration:diagnostic.generation,session:diagnosticsSession),"fresh successful scan can recover every failure class")
            check(diagnostic.availability == .available,"successful scan clears old failure guidance")
        }
        print("\(checks) room session/save lifecycle checks passed; no ARKit session executed.")
    }
}
