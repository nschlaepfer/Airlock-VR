import Foundation
import simd

// Source-level integration of observed geometry, grip and teleport intent.
// Relaxing the unused ring/little fingers after aim begins is not a request to
// cancel; the pointing finger, thumb/middle release and tracking remain decisive.
@main enum TeleportPostureContinuityTests {
    static var checks=0,failures=0
    static func check(_ ok:Bool,_ why:String){checks+=1;if !ok{failures+=1;print("FAIL: \(why)")}}
    static func main() {
        for side in 0...1 {for hz in [60,90,120] {for scale:Float in [0.7,1,1.4] {
            let knuckles=[SIMD3<Float>(-0.025,0.07,0),SIMD3(0,0.08,0),SIMD3(0.02,0.075,0),SIMD3(0.045,0.06,0)]
            func sample(_ pinch:Bool,_ relaxed:Bool)->KleptonHandSample {
                func point(_ p:SIMD3<Float>)->SIMD3<Float>{SIMD3(side==0 ? -p.x:p.x,p.y,p.z)*scale}
                var fingers=knuckles.enumerated().map {i,k in
                    KleptonFingerSample(base:point(k*0.5),knuckle:point(k),tip:point(k+SIMD3(0,0.08,0)))
                }
                if relaxed {for i in 2...3 {fingers[i].tip=point(knuckles[i]*0.75+SIMD3(0,0.045,0))}}
                return .init(tracked:true,wrist:point(.zero),thumb:pinch ? fingers[1].tip:point(SIMD3(-0.1,0.04,0)),
                    indexMiddle:point(knuckles[0]+SIMD3(0,0.035,0)),indexDistal:point(knuckles[0]+SIMD3(0,0.06,0)),fingers:fingers)
            }
            var state=KleptonTeleportIntent(),time=1.0
            func step(_ pinch:Bool,_ relaxed:Bool,edit:(inout KleptonHandSample)->Void={_ in},room:Bool=true)->KleptonTeleportIntent.Output {
                time+=1/Double(hz);var hand=sample(pinch,relaxed);edit(&hand)
                #if CONTINUOUS_POSTURE
                let qualified=state.hasActiveAim
                #else
                let qualified=false // Build70 caller: no established grip in this scenario.
                #endif
                let geometry=KleptonTeleportGesture.measure(hand,scale:scale,allowCarrying:qualified)
                return state.update(.init(time:time,observedAt:time,hand:side,tracked:hand.tracked,
                    pointing:geometry?.pointing ?? false,pinch:geometry?.pinch,destinationAuthority:.nativeEngine,
                    competingInteraction:!room || !(geometry?.available ?? false)))
            }
            func hold(_ pinch:Bool,_ relaxed:Bool)->[KleptonTeleportIntent.Output] {
                (0..<Int(ceil(0.3*Double(hz)))).map{_ in step(pinch,relaxed)}
            }
            check(hold(false,true).allSatisfy{!$0.aiming},"relaxed fingers alone cannot claim a new teleport")
            check(hold(true,true).allSatisfy{!$0.aiming},"unqualified starting grip still cannot begin")
            _=hold(false,false);check(hold(true,false).last!.aiming,"qualified open-finger start aims")
            let during=hold(true,true)
            check(during.allSatisfy{$0.aiming && $0.event != .cancelled},"relaxing unused fingers must preserve established aim")
            check(hold(false,true).filter{$0.event == .committed}.count==1,"deliberate thumb-middle release commits once with fingers relaxed")
            for failure in 0..<4 {
                _=hold(false,false);_=hold(true,false)
                let result=step(true,true,edit:{s in
                    if failure==0 {s.tracked=false}
                    if failure==1 {s.fingers[0].tip=s.fingers[0].knuckle}
                    if failure==2 {s.fingers[2].tip=nil}
                },room:failure != 3)
                check(result.event == .cancelled && !result.aiming,"loss, bent pointer, missing joints or physical guard must cancel")
                check(hold(true,true).allSatisfy{!$0.aiming && $0.event != .committed},"cancelled aim cannot rearm from a held pinch")
            }
        }}}
        print("\(checks) observed-posture continuity checks; \(failures) failures. No physical teleport acceptance.")
        if failures>0 {exit(1)}
    }
}
