import Foundation
import simd

// Deterministic stress trajectories, not recorded human hands. Exercise the
// interaction state machine across cadence changes, outages and clock faults.
@main enum HandStreamStress {
    static var seed: UInt64 = 0x48414E44
    static var checked = 0
    static func random() -> Float {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Float(seed >> 40) / Float(1 << 24)
    }
    static func check(_ value: Bool, _ message: String) {
        checked += 1
        if !value { fatalError(message) }
    }
    static func open(_ hand: Int) -> KleptonHandSample {
        let direction: Float = hand == 0 ? -1 : 1
        let knuckles = [SIMD3<Float>(-0.025,0.07,0),SIMD3<Float>(0,0.08,0),SIMD3<Float>(0.02,0.075,0),SIMD3<Float>(0.04,0.06,0)]
        func mirror(_ p:SIMD3<Float>) -> SIMD3<Float> {SIMD3(p.x*direction,p.y,p.z)}
        return .init(tracked:true,wrist:.zero,thumb:mirror(SIMD3(-0.06,0.04,0)),
            indexMiddle:mirror(SIMD3(-0.025,0.085,0)),indexDistal:mirror(SIMD3(-0.025,0.105,0)),
            fingers:knuckles.map{.init(base:mirror($0*0.5),knuckle:mirror($0),tip:mirror($0+SIMD3(0,0.08,0)))})
    }
    static func main() {
        var streams=[KleptonHandGestureStream(triggerMode: .pinch),KleptonHandGestureStream(triggerMode: .pinch)]
        var time=1.0
        for episode in 0..<1000 {
            let hand=episode%2
            let relaxed=open(hand)
            var closed=relaxed;closed.thumb=closed.fingers[0].tip
            func update(_ sample:KleptonHandSample, tracked:Bool=true, sampleTime:Double?=nil) -> KleptonGestureOutput {
                time += 1.0/Double(60+Int(random()*61))
                return streams[hand].update(sample,hand:hand,observedAt:sampleTime ?? time,now:time,poseTracked:tracked)
            }
            for _ in 0..<10 {
                var noisy=relaxed
                noisy.thumb! += SIMD3(random()-0.5,random()-0.5,random()-0.5)*0.008
                let o=update(noisy)
                check(o.rawButtons(hand:hand)==0 && o.stick == .zero,"neutral jitter caused an action")
            }
            var held=KleptonGestureOutput()
            for _ in 0..<12 {held=update(closed)}
            check(held.trigger==1,"a deliberate sustained pinch was lost")
            let lost=update(closed,tracked:false)
            check(lost.rawButtons(hand:hand)==0 && lost.grip==0 && lost.stick == .zero,"tracking loss left an action active")
            for _ in 0..<15 {
                let o=update(closed)
                check(o.rawButtons(hand:hand)==0,"closed reacquisition generated a press")
            }
            for _ in 0..<10 {_=update(relaxed)}
            for _ in 0..<12 {held=update(closed)}
            check(held.trigger==1,"fresh neutral did not rearm")
            let old=time-0.5
            check(update(closed,sampleTime:old).rawButtons(hand:hand)==0,"stale observation kept an action active")
            check(update(closed,sampleTime:time+1).rawButtons(hand:hand)==0,"future observation generated a press")
            check(update(closed,sampleTime:.nan).rawButtons(hand:hand)==0,"nonfinite clock generated a press")
            check(update(closed).rawButtons(hand:hand)==0,"clock recovery skipped neutral rearming")
        }
        print("\(checked) deterministic stream stress checks passed across 1,000 alternating-hand episodes; no physical usability claim.")
    }
}
