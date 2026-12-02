import Foundation
import simd

@main enum TriggerDiagnosticsTests {
    static var checks=0
    static func check(_ ok:Bool,_ reason:String) { checks += 1; if !ok {fatalError(reason)} }
    static func main() {
        let ks=[SIMD3<Float>(-0.025,0.07,0),SIMD3<Float>(0,0.08,0),SIMD3<Float>(0.02,0.075,0),SIMD3<Float>(0.045,0.06,0)]
        let open=KleptonHandSample(tracked:true,wrist:.zero,thumb:SIMD3(-0.06,0.04,0),
            indexMiddle:SIMD3(-0.025,0.085,0),indexDistal:SIMD3(-0.025,0.105,0),
            fingers:ks.map{.init(base:$0*0.5,knuckle:$0,tip:$0+SIMD3(0,0.08,0))})
        for hand in 0...1 {
            var m=KleptonHandGestureStream(),t=1.0
            func step(_ s:KleptonHandSample,tracked:Bool=true,observed:Double?=nil)->KleptonGestureOutput {
                t += 0.02;return m.update(s,hand:hand,observedAt:observed ?? t,now:t,poseTracked:tracked)
            }
            var pinch=open;pinch.thumb=pinch.fingers[0].tip
            check(step(pinch).triggerDiagnostic == .openToArm,"closed startup needs a neutral hand")
            check(step(open).triggerDiagnostic == .ready,"open hand arms the trigger")
            check(step(pinch).triggerDiagnostic == .dwell,"candidate press explains its debounce delay")
            for _ in 0..<5 {_=step(pinch)}
            let pressed=step(pinch)
            check(pressed.trigger == 1 && pressed.triggerDiagnostic == .pressed,"press reason must agree with actual action")
            check(step(pinch,tracked:false).triggerDiagnostic == .trackingLost,"pose loss must be identified")
            check(step(pinch).triggerDiagnostic == .openToArm,"reacquisition requires opening")
            _=step(open)
            check(step(open,observed:t-0.3).triggerDiagnostic == .staleObservation,"stale source must be identified")
            check(step(open,observed:.nan).triggerDiagnostic == .invalidClock,"invalid clock must be identified")
            _=step(open)
            var missing=open;missing.thumb=nil
            check(step(missing).triggerDiagnostic == .missingJoints,"missing finger data is not an ordinary open hand")
            _=step(open)
            var other=open;other.thumb=other.fingers[1].tip
            check(step(other).triggerDiagnostic == .otherGesture,"another finger owns the thumb")
            var curl=KleptonHandGestures(triggerMode:.indexCurl)
            check(curl.update(pinch,hand:hand,at:1).triggerDiagnostic == .thumbClearance,"curl explains thumb clearance rejection")
            check(curl.update(missing,hand:hand,at:1.02).triggerDiagnostic == .missingJoints,"missing thumb is not classified as measured proximity")
        }
        print("\(checks) trigger-diagnostic checks passed; labels explain decisions without changing controls.")
    }
}
