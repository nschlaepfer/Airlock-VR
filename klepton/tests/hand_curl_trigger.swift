import Foundation
import simd

// Procedural geometry, not a recorded user's hand or a system-menu test.
@main enum CurlTriggerTests {
    static var checks = 0
    static func check(_ ok: Bool, _ message: String) {
        checks += 1
        if !ok { fatalError(message) }
    }
    static func sample(_ hand: Int, _ curls: [Float], scale: Float = 1) -> KleptonHandSample {
        let knuckles = [SIMD3<Float>(-0.025,0.07,0), SIMD3<Float>(0,0.08,0),
                        SIMD3<Float>(0.02,0.075,0), SIMD3<Float>(0.045,0.06,0)]
        let rotation = simd_quatf(angle: 0.7, axis: simd_normalize(SIMD3<Float>(1,2,3)))
        func p(_ v: SIMD3<Float>) -> SIMD3<Float> {
            rotation.act(SIMD3(v.x * (hand == 0 ? -1 : 1), v.y, v.z) * scale) + SIMD3(1,-1,2)
        }
        return .init(tracked: true, wrist: p(.zero), thumb: p(SIMD3(-0.095,0.04,0)),
            indexMiddle: p(SIMD3(-0.025,0.085,0)), indexDistal: p(SIMD3(-0.025,0.105,0)),
            fingers: knuckles.enumerated().map { i, k in
                .init(base: p(k*0.5), knuckle: p(k), tip: p(k*0.75 + SIMD3(0,0,0.07-curls[i]*0.045)))
            })
    }
    static func main() {
        for hand in 0...1 { for scale: Float in [0.7,1,1.4] { for hz in [60,90,120] {
            var stream = KleptonHandGestureStream(triggerMode: .indexCurl), t = 1.0
            let open = sample(hand,[0,0,0,0],scale:scale)
            let curled = sample(hand,[0.9,0,0,0],scale:scale)
            func step(_ s: KleptonHandSample, pose: Bool = true, observed: Double? = nil) -> KleptonGestureOutput {
                t += 1/Double(hz)
                return stream.update(s, hand:hand, observedAt:observed ?? t, now:t, poseTracked:pose)
            }
            func hold(_ s: KleptonHandSample, seconds: Double = 0.15) -> KleptonGestureOutput {
                var o = KleptonGestureOutput()
                for _ in 0..<Int(ceil(seconds*Double(hz))) { o = step(s) }
                return o
            }
            check(hold(curled).trigger == 0,"closed startup must not fire")
            check(hold(open).rawButtons(hand:hand) == 0,"open hand stays neutral")
            for _ in 0..<5 {
                check(hold(curled,seconds:0.06).trigger == 1,"short deliberate curl selects/fires")
                check(step(open).trigger == 0,"straightening releases immediately")
                _ = hold(open,seconds:0.06)
            }
            let pressed = hold(curled)
            check(pressed.trigger == 1 && pressed.triggerClosing,"press advertises intent to pose filter")
            check(pressed.grip == 0 && !pressed.secondary && !pressed.primary && !pressed.stickClick,
                  "curl must not leak into other actions")
            check(step(curled,pose:false).trigger == 0,"tracking loss releases immediately")
            check(hold(curled).trigger == 0,"closed reacquisition cannot fire")
            _ = hold(open)
            _ = step(curled)
            let old = t
            for _ in 0..<Int(0.07*Double(hz)) {
                check(step(curled,observed:old).trigger == 0,"duplicate observations cannot finish dwell")
            }
            check(hold(curled).trigger == 1,"fresh observations finish curl dwell")
            check(step(curled,observed:t-0.5).trigger == 0,"stale samples release")
            _ = hold(open)
            var pinch = curled; pinch.thumb = pinch.fingers[0].tip
            check(hold(pinch).trigger == 0,"system-style index pinch must not also shoot")
            check(hold(curled).trigger == 0,"thumb separation while index closed cannot arm")
            _ = hold(open)
            var bad = curled; bad.thumb = nil
            check(hold(bad).trigger == 0,"unknown thumb clearance cannot fire")
            _ = hold(open)
            // Slow whole-hand closure catches cumulative changes, not only jumps.
            for i in 1...20 {
                let c = Float(i)/20
                check(step(sample(hand,[c,c,c,c],scale:scale)).trigger == 0,"grasping must not fire")
            }
            check(hold(sample(hand,[1,1,1,1],scale:scale)).trigger == 0,"holding a fist cannot auto-arm")
            let grip = sample(hand,[0,1,1,1],scale:scale)
            let shot = sample(hand,[0.9,1,1,1],scale:scale)
            check(hold(grip).grip == 1,"stable grasp remains held")
            let compound = hold(shot,seconds:0.06)
            check(compound.grip == 1 && compound.trigger == 1,"point after grab then curl fires while gripping")
            check(!compound.stickTouched,"curl with thumb clear cannot move the joystick")
            // Hysteresis: tremor around the activation boundary cannot chatter.
            for i in 0..<20 {
                check(step(sample(hand,[i%2 == 0 ? 0.67:0.73,1,1,1],scale:scale)).trigger == 1,
                      "small curl jitter cannot release a held shot")
            }
            check(step(grip).trigger == 0,"index extension releases while retaining grip")
            check(hold(sample(hand,[0.5,1,1,1],scale:scale)).trigger == 0,"partial curl below press cannot fire")
        } } }
        print("\(checks) curl-trigger checks passed across both hands, three sizes and 60/90/120 Hz; physical comfort unverified.")
    }
}
