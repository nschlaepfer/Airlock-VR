import Foundation
import simd

@main enum HandGripReleaseTests {
    static var checks=0,failures=0
    static func check(_ ok:Bool,_ why:String) {
        checks+=1;if !ok {failures+=1;if failures<=10 {print("FAIL: \(why)")}}
    }
    static func open(_ hand:Int,_ scale:Float)->KleptonHandSample {
        let sign:Float=hand==0 ? -1:1
        func p(_ value:SIMD3<Float>)->SIMD3<Float>{SIMD3(value.x*sign,value.y,value.z)*scale}
        let knuckles=[SIMD3<Float>(-0.025,0.07,0),SIMD3(0,0.08,0),SIMD3(0.02,0.075,0),SIMD3(0.04,0.06,0)]
        return .init(tracked:true,wrist:.zero,thumb:p(SIMD3(-0.06,0.04,0)),indexMiddle:p(SIMD3(-0.025,0.085,0)),indexDistal:p(SIMD3(-0.025,0.105,0)),fingers:knuckles.map{.init(base:p($0*0.5),knuckle:p($0),tip:p($0+SIMD3(0,0.08,0)))})
    }
    static func main() {
        for hand in 0...1 {for scale:Float in [0.7,1,1.4] {for hz in [60.0,90.0,120.0] {for missing in 1...3 {
            let neutral=open(hand,scale),dt=1/hz
            var closed=neutral
            for i in 1...3 {closed.fingers[i].tip=(closed.fingers[i].base!+closed.fingers[i].knuckle!)*0.5}
            var m=KleptonHandGestures(),time=1.0,out=KleptonGestureOutput()
            func step(_ sample:KleptonHandSample)->KleptonGestureOutput {time+=dt;return m.update(sample,hand:hand,at:time)}
            for _ in 0..<12 {_=step(neutral)}
            for _ in 0..<12 {out=step(closed)}
            check(out.grip==1,"fixture establishes a deliberate held grip")
            var uncertain=m,oneVisible=neutral
            for i in 1...3 where i != missing {oneVisible.fingers[i].tip=nil}
            check(uncertain.update(oneVisible,hand:hand,at:time+dt).grip==1,
                  "one open finger and two unseen fingers cannot prove release; retain existing brief grace")
            var releasing=neutral;releasing.fingers[missing].tip=nil
            out=step(releasing)
            check(out.grip==0,"two fully open grip fingers must release even if the third is unseen")
            check(out.trigger==0 && !out.primary && !out.secondary && !out.menu && !out.stickTouched,
                  "partial release cannot turn into another gesture")
            check(step(closed).grip==0,"closing after proven release starts a new dwell, not an immediate old hold")
            for _ in 0..<12 {out=step(closed)}
            check(out.grip==1,"proven neutral then observed closing can deliberately grab again")
            // Keep the original brief grace when known fingers do not settle
            // the grip decision. No pose for the missing finger is fabricated.
            var ambiguous=closed;ambiguous.fingers[missing].tip=nil
            check(step(ambiguous).grip==1,"genuinely uncertain isolated finger loss retains brief existing hold")
            for _ in 0..<12 {out=step(ambiguous)}
            check(out.grip==0,"uncertain hold still expires at the existing grace limit")
            check(step(closed).grip==0,"expired uncertainty cannot regrab without neutral")
            // Full-data completions provide an independent oracle: regardless
            // of the hidden finger pose, two open fingers force a release.
            for hidden:Float in [0,0.25,0.5,0.75,1] {
                var oracle=KleptonHandGestures(),t=2.0
                for _ in 0..<12 {t+=dt;_=oracle.update(neutral,hand:hand,at:t)}
                for _ in 0..<12 {t+=dt;_=oracle.update(closed,hand:hand,at:t)}
                var completed=neutral
                let mid=(closed.fingers[missing].base!+closed.fingers[missing].knuckle!)*0.5
                completed.fingers[missing].tip=mid+SIMD3(0,scale*(0.07-0.045*hidden),0)
                t+=dt;check(oracle.update(completed,hand:hand,at:t).grip==0,"all hidden-finger completions agree the grip is released")
            }
        }}}}
        print("\(checks) partial-grip release checks; \(failures) failures. Scripted hands; no physical throw timing measured.")
        if failures>0 {exit(1)}
    }
}
