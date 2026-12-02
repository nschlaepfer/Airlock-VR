import Foundation

@main enum TeleportIntentTests {
    static var checks = 0
    static func check(_ ok: Bool, _ why: String) { checks += 1; if !ok { fatalError(why) } }
    static func main() {
        for hand in 0...1 { for hz in [60,90,120] {
            var m = KleptonTeleportIntent(), t = 1.0
            func step(_ pinch: Float?, edit: (inout KleptonTeleportObservation) -> Void = { _ in }) -> KleptonTeleportIntent.Output {
                t += 1/Double(hz)
                var i = KleptonTeleportObservation(time:t,observedAt:t,hand:hand,pinch:pinch,targetValid:true,targetToken:7)
                edit(&i); return m.update(i)
            }
            func hold(_ pinch: Float, seconds: Double = 0.25) -> [KleptonTeleportIntent.Output] {
                (0..<Int(ceil(seconds*Double(hz)))).map { _ in step(pinch) }
            }
            check(hold(1).allSatisfy { $0.event == .none && !$0.aiming },"closed startup cannot aim")
            for _ in 0..<3 {
                _ = hold(0)
                let press = hold(1)
                check(press.filter { $0.event == .began }.count == 1,"deliberate hold begins once")
                check(press.last!.aiming,"held aim remains active")
                let release = hold(0)
                check(release.filter { $0.event == .committed }.count == 1,"fresh deliberate release commits exactly once")
                check(release.first { $0.event == .committed }?.targetToken == 7,"commit retains the destination being confirmed")
            }
            // Every interruption during aim must cancel, including during the
            // release-confirmation window. Closed reacquisition cannot rearm.
            for failure in 0..<13 {
                _ = hold(0); _ = hold(1)
                _ = step(0)
                let o = step(0) { i in
                    switch failure {
                    case 0: i.tracked = false
                    case 1: i.observedAt = i.time - 0.2
                    case 2: i.observedAt = i.time + 1
                    case 3: i.pointing = false
                    case 4: i.pinch = nil
                    case 5: i.pinch = .nan
                    case 6: i.targetValid = false
                    case 7: i.competingInteraction = true
                    case 8: i.cancelRequested = true
                    case 9: i.context = 1
                    case 10: i.hand = 1-hand
                    case 11: i.targetToken = nil
                    default: i.targetToken = 8
                    }
                }
                check(o.event == .cancelled && !o.aiming,"interruption during release must cancel")
                check(hold(1).allSatisfy { $0.event != .committed && !$0.aiming },"closed recovery must stay blocked")
            }
            _ = hold(0); _ = hold(1)
            let firstRelease = step(0); let observed = t
            check(firstRelease.event == .none && firstRelease.aiming,"release requires fresh confirmation")
            for _ in 0..<Int(0.07*Double(hz)) {
                let o=step(0) { $0.observedAt = observed }
                check(o.event == .none && o.aiming,"duplicate observations cannot confirm teleport")
            }
            check(step(0).event == .committed,"a new confirming observation can commit")
            _ = hold(0); _ = hold(1); _ = step(0)
            let releaseTime = t
            check(step(0) { $0.observedAt = releaseTime; $0.targetValid = false }.event == .cancelled,
                  "a destination invalidated between hand observations must cancel immediately")
            _ = hold(0)
            var began = false
            while !began { began = step(1).event == .began }
            check(step(0).event == .cancelled,"a very short aim must cancel, not travel")
            _ = hold(0); _ = hold(1)
            t += 1
            check(step(0).event == .cancelled,"render interruption cannot become release")
            check(hold(1).allSatisfy { !$0.aiming },"frame-gap recovery requires neutral")
            // A clock fault must also cancel while the source repeats.
            _ = hold(0); _ = hold(1)
            check(step(0) { $0.time = .nan }.event == .cancelled,"nonfinite clock cannot confirm")
        } }
        print("\(checks) teleport-intent checks passed; no game bridge or headset teleport executed.")
    }
}
