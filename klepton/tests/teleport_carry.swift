import Foundation
import simd
@main enum CarryGestureTests {
    static var checks=0
    static func check(_ ok:Bool,_ why:String){checks+=1;if !ok{fatalError(why)}}
    static func hand(_ closed:Bool,_ pinch:Bool)->KleptonHandSample {
        let k=[SIMD3<Float>(-0.025,0.07,0),SIMD3(0,0.08,0),SIMD3(0.02,0.075,0),SIMD3(0.045,0.06,0)]
        var f=k.map {v in KleptonFingerSample(base:v*0.5,knuckle:v,tip:v*0.75+SIMD3(0,closed ? 0.025:0.08,0))}
        f[0].tip=k[0]+SIMD3(0,0.08,0)
        return .init(tracked:true,wrist:.zero,thumb:pinch ? f[1].tip:SIMD3(-0.1,0.04,0),
                     indexMiddle:k[0]+SIMD3(0,0.035,0),indexDistal:k[0]+SIMD3(0,0.06,0),fingers:f)
    }
    static func main() {
        for side in 0...1 {for hz in [60,90,120] {
            var stream=KleptonHandGestureStream(triggerMode:.pinch),time=1.0
            let dt=1/Double(hz)
            func step(_ sample:KleptonHandSample,_ owns:Bool=false)->KleptonGestureOutput {
                time+=dt
                let raw=stream.update(sample,hand:side,observedAt:time,now:time,poseTracked:sample.tracked)
                if owns {stream.resetSelection(at:time);return raw.reservingTeleport(preserveGrip:true)}
                return raw
            }
            for _ in 0..<12 {_=step(hand(false,false))}
            for _ in 0..<12 {_=step(hand(true,false))}
            check(step(hand(true,false)).grip==1,"established grip before teleport")
            let held=hand(true,true)
            let legacy=KleptonTeleportGesture.measure(held,scale:stream.handScale)!
            check(!legacy.available && !legacy.claimsInput,"legacy pose override cannot claim carrying gesture")
            let carry=KleptonTeleportGesture.measure(held,scale:stream.handScale,allowCarrying:true)!
            check(carry.pointing && carry.carryingPose && carry.available && carry.claimsInput,"qualified separate route allows a pointed carrying grip")
            for _ in 0..<30 {
                let v=step(held,true)
                check(v.grip==1,"aiming must not drop an established grip")
                check(v.trigger==0 && !v.primary && !v.secondary && !v.menu && !v.stickClick && v.stick == .zero,"teleport reserves competing controls")
            }
            for _ in 0..<12 {
                let v=step(held)
                check(v.grip==1,"leaving teleport keeps the grip latch")
                check(!v.secondary,"held middle pinch cannot become a new selection after teleport")
            }
            for _ in 0..<12 {_=step(hand(true,false))}
            var selected=false
            for _ in 0..<12 {selected = step(held).secondary || selected}
            check(selected,"ordinary selection returns after a new open/close")
            check(step(hand(false,false),true).grip==0,"reservation preserves deliberate grip release rather than holding the object forever")
            for _ in 0..<12 {_=step(hand(true,false))}
            check(step(hand(true,false)).grip==1,"grip reacquired for missing-joint test")
            var missing=hand(true,false)
            for i in 1...3 {missing.fingers[i].tip=nil}
            var after=KleptonGestureOutput()
            for _ in 0..<Int(ceil(0.14/dt)) {after=step(missing,true)}
            check(after.grip==0,"selection resets cannot extend missing-grip grace")
            var lost=held;lost.tracked=false
            check(step(lost,true).grip==0,"whole-hand loss remains neutral")
        }}
        print("\(checks) carry-gesture reservation checks passed; no held-object gameplay acceptance.")
    }
}
