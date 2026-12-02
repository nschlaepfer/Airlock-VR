import Foundation
import simd

// Independent Valve reference joints, then a constructed thumb-middle contact.
// Tests geometry/action semantics, not physical visibility or game selection.
@main enum SlidePinchArbitrationTests {
    static var checks=0
    static func check(_ ok:Bool,_ why:String) {checks+=1;if !ok {fatalError(why)}}
    static func poses(_ name:String,_ source:String)throws->[[SIMD3<Float>]] {
        let start=source.range(of:"kRef\(name)[2][31][7] = {")!,end=source.range(of:"};",range:start.upperBound..<source.endIndex)!
        let body=String(source[start.upperBound..<end.lowerBound])
        let regex=try NSRegularExpression(pattern:#"[-+]?[0-9]*\.?[0-9]+(?:[eE][-+]?[0-9]+)?(?=f)"#)
        let values=regex.matches(in:body,range:NSRange(body.startIndex...,in:body)).map{Float(body[Range($0.range,in:body)!])!}
        precondition(values.count==2*31*7)
        let parents=[-1,0,1,2,3,4,1,6,7,8,9,1,11,12,13,14,1,16,17,18,19,1,21,22,23,24,0,0,0,0,0]
        return (0...1).map {hand in
            var points=[SIMD3<Float>](repeating:.zero,count:31),rotations=[simd_quatf](repeating:.init(angle:0,axis:SIMD3(1,0,0)),count:31)
            for i in 0..<31 {
                let j=(hand*31+i)*7,p=SIMD3(values[j],values[j+1],values[j+2]),q=simd_quatf(vector:SIMD4(values[j+3],values[j+4],values[j+5],values[j+6]))
                let parent=parents[i]
                if parent<0 {points[i]=p;rotations[i]=q}
                else {points[i]=points[parent]+rotations[parent].act(p);rotations[i]=rotations[parent]*q}
            }
            return points
        }
    }
    static func sample(_ points:[SIMD3<Float>],rotation:simd_quatf = .init(angle:0,axis:SIMD3(1,0,0)),scale:Float=1)->KleptonHandSample {
        var raw=[Float](repeating:0,count:182)
        for i in 1..<26 {
            let p=rotation.act(points[i]*scale)+SIMD3<Float>(0.4,1.2,-0.7)
            raw.replaceSubrange(i*7..<(i*7+7),with:[p.x,p.y,p.z,0,0,0,1])
        }
        return .init(joints:.init(poses:raw,valid:KleptonHandJoints.mask,tracked:KleptonHandJoints.mask))
    }
    static func main()throws {
        let text=try String(contentsOfFile:CommandLine.arguments[1],encoding:.utf8)
        let open=try poses("Open",text),fist=try poses("Fist",text)
        let on=KleptonSlideActionAvailability(available:true,epoch:1)
        for hand in 0...1 {
            for scale:Float in [0.8,1,1.2] {for pitch:Float in [-1.57,0,1.57] {for roll:Float in [-3.14,-1.57,0,1.57,3.14] {
                let q=simd_quatf(angle:pitch,axis:SIMD3(1,0,0))*simd_quatf(angle:roll,axis:SIMD3(0,0,1))
                let neutral=sample(open[hand],rotation:q,scale:scale)
                var middle=sample(fist[hand],rotation:q,scale:scale);middle.thumb=middle.fingers[1].tip
                var mapper=KleptonHandGestures(),time=1.0,out=KleptonGestureOutput()
                mapper.setSlideActionAvailability(on)
                func drive(_ s:KleptonHandSample,_ count:Int=12)->KleptonGestureOutput {
                    for _ in 0..<count {time+=1/90;out=mapper.update(s,hand:hand,at:time)};return out
                }
                check(!drive(middle).secondary && !out.stickTouched,"closed startup may start neither slide nor new stick")
                _=drive(neutral)
                let held=drive(middle)
                check(held.secondary && held.grip==1 && !held.stickTouched && !held.primary && held.trigger==0,"fresh middle contact wins before new stick while grip survives")
                check(!drive(neutral).secondary,"opening contact releases slide")
                var offhand=KleptonHandGestures()
                offhand.setSlideActionAvailability(.init(available:false,epoch:1))
                for _ in 0..<12 {time+=1/90;_=offhand.update(neutral,hand:hand,at:time)}
                for _ in 0..<12 {time+=1/90;out=offhand.update(middle,hand:hand,at:time)}
                check(out.stickTouched && !out.secondary && out.grip==1,"unavailable/offhand route retains previous virtual-stick policy")
                offhand.setSlideActionAvailability(on)
                for _ in 0..<12 {time+=1/90;out=offhand.update(middle,hand:hand,at:time)}
                check(out.stickTouched && !out.secondary && out.grip==1,"existing active virtual stick keeps ownership")
            }}}
            let neutral=sample(open[hand])
            var middle=sample(fist[hand]);middle.thumb=middle.fingers[1].tip
            var openSupport=neutral;openSupport.fingers[1]=middle.fingers[1];openSupport.thumb=middle.thumb
            var openMiddle=middle
            openMiddle.thumb=neutral.thumb
            openMiddle.fingers[1]=neutral.fingers[1]
            var stream=KleptonHandGestureStream(),now=10.0,observation=10.0,out=KleptonGestureOutput()
            func step(_ sample:KleptonHandSample,_ context:KleptonSlideActionAvailability?,duplicate:Bool=false,tracked:Bool=true,age:Double=0)->KleptonGestureOutput {
                now+=0.02;if !duplicate {observation=now-age}
                out=stream.update(sample,hand:hand,observedAt:observation,now:now,poseTracked:tracked,slideAction:context)
                return out
            }
            let initiallyUnavailable=KleptonSlideActionAvailability(available:false,epoch:0)
            for _ in 0..<10 {_=step(neutral,initiallyUnavailable)}
            for _ in 0..<10 {_=step(openSupport,initiallyUnavailable)}
            check(out.secondary,"ordinary open-support middle pinch remains unchanged without action priority")
            check(!step(openSupport,on,duplicate:true).secondary,"action activation during a held middle contact cannot carry a press into the new context")
            for _ in 0..<5 {check(!step(openSupport,on).secondary,"activation requires a newly observed neutral middle pinch")}
            for _ in 0..<10 {_=step(neutral,on)}
            for _ in 0..<10 {_=step(middle,on)}
            check(out.secondary && out.grip==1,"stream delivers held slide and grip")
            let off=KleptonSlideActionAvailability(available:false,epoch:2)
            check(!step(middle,off,duplicate:true).secondary && out.grip==1,"duplicate observation cannot keep slide held after context loss")
            let recovered=KleptonSlideActionAvailability(available:true,epoch:3)
            check(!step(middle,recovered,duplicate:true).secondary && out.grip==1,"same observation cannot rearm after context recovery")
            for _ in 0..<10 {check(!step(middle,recovered).secondary && out.grip==1,"held contact cannot reactivate slide or drop an established grip")}
            for _ in 0..<5 {_=step(openMiddle,recovered)}
            check(out.grip==1,"fresh middle release leaves established supporting grip held")
            for _ in 0..<10 {_=step(middle,recovered)}
            check(out.secondary && out.grip==1,"fresh neutral and repress restores slide")
            _=step(middle,recovered,duplicate:true);_=step(middle,recovered,duplicate:true)
            let missed=KleptonSlideActionAvailability(available:true,epoch:5)
            check(!step(middle,missed,duplicate:true).secondary && out.grip==1,"true-false-true native epoch interrupts a cached contact even if Swift missed false")
            for _ in 0..<2 {check(!step(openMiddle,missed,age:0.06).secondary && out.grip==1,"monotonic pre-context delayed neutral cannot arm or clear grip")}
            for _ in 0..<4 {check(!step(middle,missed,age:0.06).secondary && out.grip==1,"delayed pre-context neutral must not enable a later press")}
            for _ in 0..<5 {_=step(openMiddle,missed)}
            for _ in 0..<10 {_=step(middle,missed)}
            check(out.secondary,"later fresh neutral repairs arming")
            check(!step(middle,missed,tracked:false).secondary && out.grip==0,"actual tracking loss retains existing full input-release safety")
            for _ in 0..<10 {check(!step(middle,missed).secondary,"tracking recovery closed contact cannot fire slide")}
            for _ in 0..<10 {_=step(neutral,missed)}
            for _ in 0..<10 {_=step(middle,missed)}
            check(out.secondary,"fresh observed release after tracking recovery rearms")
            check(!step(middle,missed,age:0.11).secondary,"stale optical observation stops the slide")
            // A ring pinch has an independent owner/latch. Every context edge
            // must preserve its exact published primary button and touches.
            var ring=neutral;ring.thumb=ring.fingers[2].tip
            for _ in 0..<10 {_=step(neutral,off)}
            for _ in 0..<10 {_=step(ring,off)}
            check(out.primary && !out.secondary,"ring eject establishes its own owner")
            let raw=out.rawButtons(hand:hand),touch=out.rawTouches(hand:hand)
            for context in [on,off,missed,.init(available:false,epoch:6)] {
                let held=step(ring,context,duplicate:true)
                check(held.primary && held.rawButtons(hand:hand)==raw && held.rawTouches(hand:hand)==touch,"ring eject packet is exact through a slide context transition")
                for _ in 0..<3 {check(step(ring,context).primary,"ring latch remains held on new observations too")}
            }
        }
        print("\(checks) slide-pinch arbitration checks passed; independent reference geometry and scripted context, not physical manual-slide acceptance.")
    }
}
