import Foundation

@main enum TeleportObservationTimingTests {
    static var failures=0,checks=0
    static func check(_ ok:Bool,_ why:String) {
        checks+=1;if !ok {failures+=1;print("FAIL: \(why)")}
    }
    static func main() {
        for hand in 0...1 {for hz in [60,90,120] {for delay in [0.0,0.02,0.04,0.08] {
            var intent=KleptonTeleportIntent(),time=1.0
            func step(_ pinch:Float,pointing:Bool=true,tracked:Bool=true,context:UInt64=0)->KleptonTeleportIntent.Output {
                time+=1/Double(hz)
                return intent.update(.init(time:time,observedAt:time-delay,hand:hand,context:context,
                    tracked:tracked,pointing:pointing,pinch:pinch,destinationAuthority:.nativeEngine))
            }
            for _ in 0..<8 {_=step(0,pointing:false)}
            // The required 50 ms of distinct neutral observations is already
            // present. Transport latency must not demand a second neutral dwell.
            for _ in 0...Int(ceil(0.06*Double(hz))) {_=step(0)}
            var begins=0
            for _ in 0..<Int(ceil(0.25*Double(hz))) {if step(1).event == .began {begins+=1}}
            check(begins==1,"rearm at \(hz)Hz delay=\(delay) hand=\(hand)")
            for _ in 0..<Int(ceil(0.25*Double(hz))) {_=step(0)}
            for _ in 0..<Int(ceil(0.25*Double(hz))) {_=step(1)}
            let cancelled=step(0,pointing:false)
            check(cancelled.event == .cancelled,"index bend cancels held aim")
            for _ in 0..<12 {let out=step(1);check(!out.aiming && out.event != .committed,"closed recovery never resumes or travels")}
            // Positional/tracking resets retain the render-time fence. Even a
            // fresh later pinch cannot reuse neutral samples predating loss.
            for _ in 0..<12 {_=step(0)}
            _=step(0,tracked:false)
            for _ in 0..<12 {let out=step(1);check(!out.aiming && out.event != .committed,"tracking loss requires a new neutral")}
            for _ in 0..<12 {_=step(0)}
            _=step(0,context:1)
            for _ in 0..<12 {let out=step(1,context:1);check(!out.aiming && out.event != .committed,"context changes require a new neutral")}
        }}}
        print("\(checks) teleport observation-time checks; \(failures) failures. Synthetic state transitions, not headset acceptance.")
        if failures>0 {exit(1)}
    }
}
