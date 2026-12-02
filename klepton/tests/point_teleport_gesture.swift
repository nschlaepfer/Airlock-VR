import Foundation
import simd
@main enum PointGestureTests {
    static var checks=0
    static func check(_ ok:Bool,_ reason:String){checks+=1;if !ok{fatalError(reason)}}
    static func main(){
        for hand in 0...1 {for scale:Float in [0.7,1,1.4] {
            let q=simd_quatf(angle:0.9,axis:simd_normalize(SIMD3<Float>(1,2,3)))
            func p(_ a:SIMD3<Float>)->SIMD3<Float>{q.act(SIMD3(hand==0 ? -a.x:a.x,a.y,a.z)*scale)+SIMD3(2,1,-3)}
            let ks=[SIMD3<Float>(-0.025,0.07,0),SIMD3<Float>(0,0.08,0),SIMD3<Float>(0.02,0.075,0),SIMD3<Float>(0.045,0.06,0)]
            var s=KleptonHandSample(tracked:true,wrist:p(.zero),thumb:p(SIMD3(-0.07,0.04,0)),
                indexMiddle:p(SIMD3(-0.025,0.085,0)),indexDistal:p(SIMD3(-0.025,0.105,0)),
                fingers:ks.map{.init(base:p($0*0.5),knuckle:p($0),tip:p($0+SIMD3(0,0.08,0)))})
            let open=KleptonTeleportGesture.measure(s,scale:scale)!
            check(open.pointing&&open.fingersClear&&open.pinch==0,"neutral point is not a teleport press")
            check(!open.claimsInput,"neutral pointing must leave ordinary controls available")
            s.thumb=s.fingers[1].tip
            let hold=KleptonTeleportGesture.measure(s,scale:scale)!
            check(hold.pointing&&hold.fingersClear&&hold.pinch>0.99,"thumb-middle hold while pointing is recognized")
            check(hold.claimsInput,"teleport gesture is reserved independently of room availability")
            check(abs(simd_length(hold.rayDirection)-1)<0.0001,"aim direction is unit length")
            let valid=s
            s.fingers[2].tip=(s.fingers[2].base!+s.fingers[2].knuckle!)/2
            check(!KleptonTeleportGesture.measure(s,scale:scale)!.fingersClear,"a grab-like pose cannot claim teleport")
            s=valid;s.fingers[0].tip=(s.fingers[0].base!+s.fingers[0].knuckle!)/2
            check(KleptonTeleportGesture.measure(s,scale:scale)?.pointing != true,"curled index cannot aim teleport")
            s=valid;s.thumb=SIMD3(.nan,0,0)
            check(KleptonTeleportGesture.measure(s,scale:scale)==nil,"invalid joints cannot claim teleport")
            s=valid;s.tracked=false
            check(KleptonTeleportGesture.measure(s,scale:scale)==nil,"tracking loss must remove the gesture")
        }}
        // Native authority requests Alyx's own validated teleport release. It
        // does not manufacture a target token or claim that travel happened.
        var m=KleptonTeleportIntent(),t=1.0,commit=false
        for i in 0..<40 {
            t += 0.02
            let o=m.update(.init(time:t,observedAt:t,hand:0,pinch:i<5||i>25 ? 0:1,destinationAuthority:.nativeEngine))
            if o.event == .committed {
                check(o.targetToken==nil,"native engine owns its destination");commit=true
                let duplicate=m.update(.init(time:t+0.005,observedAt:t,hand:0,pinch:0,destinationAuthority:.nativeEngine))
                check(duplicate.nativePhase==0,"duplicate after a valid commit must preserve its pending native release")
            }
        }
        check(commit,"deliberate native release creates a commit request")
        t += 0.02
        let lostAfterRelease=m.update(.init(time:t,observedAt:t,hand:0,tracked:false,pinch:0,destinationAuthority:.nativeEngine))
        check(lostAfterRelease.nativePhase==3,"tracking loss after commit must cancel any unconsumed native release")
        m = .init();t=1
        for i in 0..<20 {t += 0.02;_=m.update(.init(time:t,observedAt:t,hand:0,pinch:i<5 ? 0:1,destinationAuthority:.nativeEngine))}
        t += 0.02
        let changed=m.update(.init(time:t,observedAt:t,hand:0,pinch:0,targetValid:true,targetToken:1))
        check(changed.event == .cancelled&&changed.cancellation == .contextChanged,"destination authority cannot change mid-gesture")
        m = .init()
        _=m.update(.init(time:1,observedAt:1,hand:0,pinch:0,destinationAuthority:.nativeEngine))
        _=m.update(.init(time:1.06,observedAt:1.06,hand:0,pinch:0,destinationAuthority:.nativeEngine))
        _=m.update(.init(time:1.08,observedAt:1.06,hand:0,context:1,pinch:0,destinationAuthority:.nativeEngine))
        _=m.update(.init(time:1.10,observedAt:1.06,hand:0,context:1,pinch:0,destinationAuthority:.nativeEngine))
        _=m.update(.init(time:1.14,observedAt:1.14,hand:0,context:1,pinch:0,destinationAuthority:.nativeEngine))
        var beganFromOldNeutral=false
        for i in 0..<10 {
            let time=1.16+Double(i)*0.02
            let o=m.update(.init(time:time,observedAt:time,hand:0,context:1,pinch:1,destinationAuthority:.nativeEngine))
            beganFromOldNeutral = beganFromOldNeutral || o.event == .began
        }
        check(!beganFromOldNeutral,"a pre-recenter observation cannot count toward new neutral arming")
        print("\(checks) point-gesture/native-authority checks passed; no headset teleport claimed.")
    }
}
