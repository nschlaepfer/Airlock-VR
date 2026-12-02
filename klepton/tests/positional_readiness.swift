import Foundation
import simd

@main enum PositionalReadinessTests {
    static var checks=0,failures=0
    static func check(_ ok:Bool,_ message:String){checks+=1;if !ok{failures+=1;print("FAIL: \(message)")}}
    static func main() {
        for automatic in [false,true] {for useRoom in [false,true] {for saved in [false,true] {
            var s=KleptonRoomState(anchorID:saved ? UUID():nil)
            let token=s.begin(game:true,renderer:true,at:1,useRoom:useRoom,automatic:automatic)
            check(!s.positionalTrackingReady,"startup requires a head observation")
            s.availability(provider:true,head:true,session:token,at:1.1)
            check(s.positionalTrackingReady,"tracking readiness does not require an area or mesh")
            if !useRoom {check(!s.configured && s.availability == .notConfigured,"room opt-out stays separate")}
            let before=s.generation,trackingBefore=s.inputTrackingRevision
            s.availability(provider:true,head:false,session:token,at:1.2)
            check(!s.positionalTrackingReady && s.generation != before,"head loss interrupts even an unconfigured room")
            check(s.inputTrackingRevision != trackingBefore,"loss persists in the input context")
            s.availability(provider:true,head:true,session:token,at:1.3)
            check(s.positionalTrackingReady,"head recovery independent of map recovery")
            s.rendererReady(false,session:token);check(s.positionalTrackingReady,"optional warning graphics do not define head tracking")
            s.rendererReady(true,session:token);check(s.positionalTrackingReady,"renderer recovers")
            s.availability(provider:false,head:true,session:token,at:1.4)
            check(!s.positionalTrackingReady,"a tracked flag alone cannot override stopped provider")
            s.availability(provider:true,head:true,session:token,at:1.5)
            s.worldRecenter(began:true,at:1.6,session:token)
            s.availability(provider:true,head:true,session:token,at:1.7)
            check(!s.positionalTrackingReady,"observations during recenter do not resume controls")
            s.worldRecenter(began:false,at:1.8,session:token)
            check(!s.positionalTrackingReady,"recenter ending alone does not establish a head pose")
            s.availability(provider:true,head:true,session:token,at:1.9)
            check(s.positionalTrackingReady,"fresh post-recenter head resumes readiness")
            let inputBeforeOptOut=s.inputTrackingRevision
            s.disableRoomForGame();check(s.positionalTrackingReady && !s.configured,"opting out does not interrupt valid tracking")
            check(s.inputTrackingRevision==inputBeforeOptOut,"room preference alone does not cancel a held grip")
            let replacement=s.begin(game:true,renderer:true,at:2,useRoom:false,automatic:automatic)
            s.availability(provider:true,head:true,session:token,at:2.1)
            check(!s.positionalTrackingReady,"retired provider cannot revive replacement")
            s.availability(provider:true,head:true,session:replacement,at:2.2)
            s.end(token);check(s.positionalTrackingReady,"retired teardown cannot close replacement")
            s.end(replacement);check(!s.positionalTrackingReady,"ended owner cannot retain readiness")
        }}}
        var identity=matrix_identity_float4x4;identity[3]=SIMD4(1,1.6,-2,1)
        for running in [false,true] {for tracked in [false,true] {
            for kind in 0..<5 {
                var m=identity
                if kind==1 {m[0].x=2};if kind==2 {m[3].x = .nan};if kind==3 {m[3].w=0}
                let p=KleptonRoomState.trackedHeadPosition(provider:running,tracked:tracked,matrix:kind==4 ? nil:m)
                check((p != nil)==(running && tracked && kind==0),"head and hand paths share provider/rigid qualification")
                if let p {check(p==SIMD3(1,1.6,-2),"preserve the actual physical head position")}
            }
        }}
        print("\(checks) positional-readiness checks; \(failures) failures. Portable state only, no ARKit/headset.")
        if failures>0 {exit(1)}
    }
}
