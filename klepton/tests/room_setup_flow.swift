import Foundation
import simd
@main enum RoomSetupFlowTests {
    static var n=0
    static func check(_ ok:Bool,_ why:String){n+=1;if !ok{fatalError(why)}}
    static func main() {
        let floor=matrix_identity_float4x4,id=UUID()
        var head=floor;head[3].y=1.6
        check(KleptonRoomArea.placement(head:head,floor:floor,extent:SIMD2(0.5,0.5))==nil,"a small detected patch cannot certify a full footprint")
        let preview=KleptonRoomArea.floorPreview(head:head,floor:floor)!
        check(abs(preview.worldFromArea[3].y)<0.00001,"preview can still use the observed floor height")
        check(abs(simd_distance(preview.corners[0],preview.corners[1])-1.524)<0.00001,"preview retains the complete requested dimensions")
        for pitch:Float in [-Float.pi/2,Float.pi/2] {
            var looking=simd_float4x4(simd_quatf(angle:pitch,axis:SIMD3(1,0,0)));looking[3]=head[3]
            let visible=KleptonRoomArea.floorPreview(head:looking,floor:floor)
            check(visible != nil,"looking directly down or up must not hide a valid floor preview")
            check(visible.map{abs($0.worldFromArea[3].y)<0.00001} ?? false,"vertical gaze keeps the preview on the reference floor")
        }
        var draft=KleptonRoomPlacementDraft(),movingStability=KleptonRoomPlacementStability(),placedStability=KleptonRoomPlacementStability()
        check(draft.place(preview,on:id,worldFromFloor:floor),"explicit placement freezes relative to its reference")
        var movingReady=false,placedReady=false
        for i in 0..<30 {
            var moved=simd_float4x4(simd_quatf(angle:Float(i)*0.1,axis:SIMD3(0,1,0)))
            moved[3]=SIMD4(Float(i)*0.03,1.6,0,1)
            let proposal=KleptonRoomArea.floorPreview(head:moved,floor:floor)!
            movingReady=movingStability.update(proposal,at:1+Double(i)/30)
            let fixed=draft.area(on:id,worldFromFloor:floor)!
            placedReady=placedStability.update(fixed,at:1+Double(i)/30)
            check(fixed.worldFromArea==preview.worldFromArea,"looking around cannot move the placed square")
        }
        check(!movingReady && placedReady,"placed square can become confirmable while head moves")
        var rebase=simd_float4x4(simd_quatf(angle:0.7,axis:SIMD3(0,1,0)));rebase[3]=SIMD4(2,0,-3,1)
        check(draft.area(on:id,worldFromFloor:rebase)!.worldFromArea==rebase*preview.worldFromArea,"reference rebasing moves the draft with the physical floor")
        check(draft.area(on:UUID(),worldFromFloor:floor)==nil,"foreign floor cannot replace the placed reference")
        draft.reset();check(!draft.locked,"reposition explicitly unlocks the preview")
        var room=KleptonRoomState(anchorID:id)
        let token=room.begin(game:true,renderer:true,at:1)
        room.availability(provider:true,head:true,session:token,at:1.01)
        room.observe(id:id,matrix:floor,tracked:true,removed:false,at:1.02,session:token)
        let generation=room.generation;room.disableRoomForGame()
        check(!room.configured && room.area==nil && room.availability == .notConfigured,"fallback withdraws custom calibration instead of faking readiness")
        check(room.anchorID==id && room.generation>generation,"fallback preserves saved area and changes input context")
        let again=room.begin(game:true,renderer:true,at:2,useRoom:true)
        check(room.configured && room.area==nil && room.isCurrent(again),"next normal session reacquires saved area")
        let status=KleptonMovementStatus.shared;status.begin(1)
        status.publish(.init(cue:.showHands,roomReady:true,handsVisible:1,spaceReady:true,readyForGame:false,time:1),session:1)
        check(!status.startupReady(at:1.01),"default guide still waits for hands")
        status.requestContinue();check(status.startupReady(at:1.01),"explicit continue permits one-hand gameplay")
        check(!status.snapshot(at:1.01).readyForGame,"manual continue does not claim both hands are tracked")
        check(!status.startupReady(at:2),"manual continue cannot accept stale tracking")
        status.begin(2);status.publish(.init(cue:.findRoom,roomRequired:true,spaceReady:false,time:2),session:2)
        status.requestContinue();check(!status.startupReady(at:2.01),"room loss requires explicit boundary opt-out, not a hidden bypass")
        var feedback=KleptonMovementFeedback()
        let noPosition=feedback.update(room:.notConfigured,guardAllows:false,hands:2,teleportEnabled:false,claimsGesture:false,intent:nil,at:3,positionalTrackingReady:false)
        check(!noPosition.spaceReady && !noPosition.readyForGame && noPosition.cue == .positionLost,"opting out of custom boundary does not bypass positional tracking")
        status.begin(3);status.publish(noPosition,session:3);status.requestContinue()
        check(!status.startupReady(at:3.01),"explicit continue cannot bypass positional tracking loss")
        print("\(n) room setup/launch flow checks passed; physical preview still requires retest.")
    }
}
