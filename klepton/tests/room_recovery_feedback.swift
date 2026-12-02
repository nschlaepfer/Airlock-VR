import Foundation
import simd

@main enum RoomRecoveryFeedbackTests {
    static var checks=0,failures=0
    static func check(_ ok:Bool,_ reason:String){checks+=1;if !ok{failures+=1;if failures<=12 {print("FAIL: \(reason)")}}}
    static func main() {
        for useRoom in [false,true] {for automatic in [false,true] {
            var state=KleptonRoomState(anchorID:UUID()),feedback=KleptonMovementFeedback(),time=1.0
            let token=state.begin(game:true,renderer:false,at:time,useRoom:useRoom,automatic:automatic)
            state.availability(provider:true,head:true,session:token,at:1.01)
            func frame(_ intent:KleptonTeleportIntent.Output?=nil)->KleptonMovementFrame {
                time+=0.02
                // Same independent positional signal used by Controllers.
                return feedback.update(room:state.availability,guardAllows:true,hands:2,
                    teleportEnabled:useRoom,claimsGesture:false,intent:intent,at:time,
                    positionalTrackingReady:state.positionalTrackingReady)
            }
            var f=frame()
            check(state.positionalTrackingReady,"disabled or failed warning renderer cannot erase a valid physical head")
            if useRoom {
                #if LEGACY_CUE
                check(f.cue.title == "Room warnings cannot be displayed","warning-renderer failure gets its own cause")
                #else
                check(f.cue == .roomDisplayUnavailable,"warning-renderer failure gets its own cause")
                #endif
                check(!f.readyForGame && !f.spaceReady,"configured warning failure still blocks readiness")
                check(!f.cue.detail.contains("light") && !f.cue.detail.contains("World Sensing"),"graphics failure must not instruct lighting or sensing-permission repair")
            } else {check(f.readyForGame && f.spaceReady && !f.roomRequired,"room opt-out works without constructing warning graphics")}
            let inputRevision=state.inputTrackingRevision
            state.disableRoomForGame()
            // Opt-out updates the user's teleport preference in the live UI.
            let opted=feedback.update(room:state.availability,guardAllows:false,hands:2,
                teleportEnabled:false,claimsGesture:false,intent:nil,at:time+0.001,
                positionalTrackingReady:state.positionalTrackingReady)
            check(opted.readyForGame,"system-protections option can actually continue after warning failure")
            check(state.inputTrackingRevision==inputRevision,"preference does not impersonate tracking loss")
            state.availability(provider:true,head:false,session:token,at:time+0.002)
            f=feedback.update(room:state.availability,guardAllows:true,hands:2,teleportEnabled:false,
                claimsGesture:false,intent:.init(aiming:false,event:.committed),at:time+0.003,
                positionalTrackingReady:state.positionalTrackingReady)
            check(f.cue == .positionLost && !f.readyForGame,"real head loss still wins with room mode off")
            check(f.cue != .requested,"position loss cannot preserve a stale teleport request")
            state.availability(provider:true,head:true,session:token,at:time+0.004)
            f=feedback.update(room:state.availability,guardAllows:true,hands:2,teleportEnabled:false,
                claimsGesture:false,intent:nil,at:time+0.005,positionalTrackingReady:state.positionalTrackingReady)
            check(f.readyForGame && f.cue != .requested,"recovery restores readiness without replaying travel feedback")
        }}
        print("\(checks) room recovery feedback checks; \(failures) failures. Portable state-to-feedback integration, no headset.")
        if failures>0 {exit(1)}
    }
}
