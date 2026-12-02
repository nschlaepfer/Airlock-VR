import Foundation
import simd

@main enum RoomScanFailureTests {
    static var checks=0,failures=0
    static func check(_ ok:Bool,_ why:String) {
        checks+=1;if !ok {failures+=1;if failures<=10 {print("FAIL: \(why)")}}
    }
    static func checkDelivery(_ result:Bool,_ expected:Bool,_ why:String) {
        // The old callback returned Void. Its reproduction checks only actual
        // state damage, not a return contract that it did not provide.
        #if !BASELINE_SCAN_FAILURE
        check(result==expected,why)
        #endif
    }
    static func deliver(_ state:inout KleptonRoomState,_ issue:KleptonRoomScanIssue,_ generation:UInt64,_ session:UInt64)->Bool {
        #if BASELINE_SCAN_FAILURE
        // The original scanner failure callback discarded the build generation
        // and called this actual state method with only its session token.
        state.invalidateAutomatic(unavailable:issue == .unavailable,issue:issue,session:session)
        return true
        #else
        return state.invalidateAutomatic(unavailable:issue == .unavailable,issue:issue,expectedGeneration:generation,session:session)
        #endif
    }
    static func main() {
        let room=UUID(),area=KleptonRoomArea(worldFromArea:matrix_identity_float4x4,sideLength:3)!
        for issue:KleptonRoomScanIssue in [.learning,.floorUnseen,.clearSpaceUnavailable,.unavailable] {
            for interruption in 0..<5 {
                var state=KleptonRoomState()
                let session=state.begin(game:true,renderer:true,at:1,automatic:true)
                state.availability(provider:true,head:true,session:session,at:1.01)
                check(state.installAutomaticArea(area,roomID:room,expectedGeneration:state.generation,session:session),"initial scan available")
                let started=state.generation
                switch interruption {
                case 0:state.recenter(session:session)
                case 1:
                    state.availability(provider:true,head:false,session:session,at:1.02)
                    state.availability(provider:true,head:true,session:session,at:1.03)
                case 2:
                    state.availability(provider:false,head:false,session:session,at:1.02)
                    state.availability(provider:true,head:true,session:session,at:1.03)
                case 3:state.disableRoomForGame()
                default:
                    state.end(session)
                    let replacement=state.begin(game:true,renderer:true,at:2,automatic:true)
                    state.availability(provider:true,head:true,session:replacement,at:2.01)
                }
                let revision=state.revision,generation=state.generation,availability=state.availability,matrix=state.area?.worldFromArea
                checkDelivery(deliver(&state,issue,started,session),false,"old scan failure is rejected after interruption \(interruption)")
                check(state.revision==revision && state.generation==generation,"stale failure cannot cancel a new interaction context")
                check(state.availability==availability && state.area?.worldFromArea==matrix,"stale failure cannot remove retained room or replace current guidance")
            }
            var current=KleptonRoomState()
            let token=current.begin(game:true,renderer:true,at:3,automatic:true)
            current.availability(provider:true,head:true,session:token,at:3.01)
            check(current.installAutomaticArea(area,roomID:room,expectedGeneration:current.generation,session:token),"fresh map installed")
            checkDelivery(deliver(&current,issue,current.generation,token),true,"current scan failure accepted")
            check(current.area==nil && current.availability==issue.availability,"current failure clears room and supplies correct guidance")
            let generation=current.generation
            checkDelivery(deliver(&current,issue,generation,token),true,"unchanged current failure accepted")
            check(current.generation==generation,"unchanged current failure cannot churn generation")
            // Live provider failures have no captured build generation and must
            // still invalidate immediately, independently of scan completion.
            check(current.installAutomaticArea(area,roomID:room,expectedGeneration:current.generation,session:token),"recover after scan error")
            current.invalidateAutomatic(unavailable:true,session:token)
            check(current.area==nil && current.availability == .scanUnavailable,"live provider failure still invalidates immediately")
        }
        // Permission or provider failure can mean no scanner task is running.
        // Head recovery alone must not advertise that scanning has resumed.
        for hadMap in [false,true] {for stoppedProvider in [false,true] {for failBeforeLoss in [false,true] {
            var state=KleptonRoomState()
            let session=state.begin(game:true,renderer:true,at:10,automatic:true)
            state.availability(provider:true,head:true,session:session,at:10.01)
            if hadMap {check(state.installAutomaticArea(area,roomID:room,expectedGeneration:state.generation,session:session),"initial optional map available")}
            for cycle in 0..<3 {
                let t=11+Double(cycle)
                if failBeforeLoss {state.invalidateAutomatic(unavailable:true,session:session)}
                let beforeLoss=state.generation
                state.availability(provider:!stoppedProvider,head:false,session:session,at:t)
                if !failBeforeLoss {state.invalidateAutomatic(unavailable:true,session:session)}
                check(state.availability == (stoppedProvider ? .starting:.positionUnavailable),"head/provider loss keeps immediate precedence over scan error")
                state.availability(provider:true,head:true,session:session,at:t+0.01)
                check(state.availability == .scanUnavailable && state.area==nil,"head recovery cannot clear an unresolved scan failure or pretend to map")
                state.recenter(session:session)
                state.rendererReady(false,session:session)
                check(state.availability == .rendererUnavailable,"renderer failure has immediate precedence")
                state.rendererReady(true,session:session)
                check(state.availability == .scanUnavailable,"recenter and renderer recovery cannot clear scan failure")
                check(!state.invalidateAutomatic(unavailable:false,issue:.learning,expectedGeneration:beforeLoss,session:session),"pre-loss scanner callback cannot falsely report recovery")
                check(state.availability == .scanUnavailable,"stale learning cannot erase unresolved scan failure")
            }
            check(state.invalidateAutomatic(unavailable:false,issue:.learning,expectedGeneration:state.generation,session:session),"current scanner may explicitly report renewed learning")
            check(state.availability == .anchorUnavailable,"actual scanner retry replaces unavailable guidance")
            state.invalidateAutomatic(unavailable:true,session:session)
            check(state.installAutomaticArea(area,roomID:room,expectedGeneration:state.generation,session:session),"fresh successful map can recover a persistent error")
            state.availability(provider:true,head:false,session:session,at:15)
            state.availability(provider:true,head:true,session:session,at:15.01)
            check(state.area==nil && state.availability == .anchorUnavailable,"successful map cleared the error; later head loss requires a new map")
            state.invalidateAutomatic(unavailable:true,session:session)
            let replacement=state.begin(game:true,renderer:true,at:16,automatic:true)
            state.availability(provider:true,head:true,session:replacement,at:16.01)
            check(state.availability == .anchorUnavailable,"new session begins learning without inheriting old failure")
            state.invalidateAutomatic(unavailable:true,session:session)
            check(state.availability == .anchorUnavailable,"old failed session cannot poison the replacement")
        }}}
        print("\(checks) scan-failure lifecycle checks; \(failures) failures. No ARKit session executed.")
        if failures>0 {exit(1)}
    }
}
