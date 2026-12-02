import Foundation
import simd

// Compiled with an exact frozen85 mapper renamed by the evidence runner.
// Geometry is synthetic. Native sink checks separately use pinned owned files.
@main enum SupportStickExclusionTests {
    static var checks = 0, parity = 0
    static func check(_ ok: Bool, _ why: String) { checks += 1; if !ok { fatalError(why) } }
    static func same(_ a: KleptonGestureOutput, _ b: KleptonGestureOutput) -> Bool {
        a.trigger.bitPattern == b.trigger.bitPattern && a.triggerClosing == b.triggerClosing &&
        a.opticalFireMode == b.opticalFireMode && a.opticalFire == b.opticalFire &&
        a.triggerDiagnostic == b.triggerDiagnostic && a.grip.bitPattern == b.grip.bitPattern &&
        a.primary == b.primary && a.secondary == b.secondary && a.menu == b.menu &&
        a.stickClick == b.stickClick && a.stickTouched == b.stickTouched &&
        a.stick.x.bitPattern == b.stick.x.bitPattern && a.stick.y.bitPattern == b.stick.y.bitPattern
    }
    static func noStick(_ o: KleptonGestureOutput) -> Bool {
        o.stick == .zero && !o.stickTouched && !o.stickClick
    }
    static func open(_ hand: Int) -> KleptonHandSample {
        let k: [SIMD3<Float>] = [SIMD3(-0.025,0.07,0),SIMD3(0,0.08,0),SIMD3(0.02,0.075,0),SIMD3(0.04,0.06,0)]
        func p(_ v: SIMD3<Float>) -> SIMD3<Float> { SIMD3(hand == 0 ? -v.x : v.x,v.y,v.z) }
        return .init(tracked:true,wrist:.zero,thumb:p(SIMD3(-0.06,0.04,0)),
            indexMiddle:p(SIMD3(-0.025,0.085,0)),indexDistal:p(SIMD3(-0.025,0.105,0)),
            fingers:k.map{.init(base:p($0*0.5),knuckle:p($0),tip:p($0+SIMD3(0,0.08,0)))})
    }
    static func fist(_ hand: Int, x: Float = 0, y: Float = 0) -> KleptonHandSample {
        var s = open(hand)
        for i in 0..<4 { s.fingers[i].tip = (s.fingers[i].base! + s.fingers[i].knuckle!) / 2 }
        let ix: Float = hand == 0 ? 0.025 : -0.025
        s.indexMiddle=SIMD3(ix,0.065,0.03);s.indexDistal=SIMD3(ix,0.055,0.025)
        s.thumb=(s.indexMiddle!+s.indexDistal!)/2+SIMD3(x,y,0.01)
        return s
    }
    static func transformed(_ s: KleptonHandSample, scale: Float, rotation: Float) -> KleptonHandSample {
        let q=simd_quatf(angle:rotation,axis:simd_normalize(SIMD3<Float>(1,2,3)))
        func p(_ v:SIMD3<Float>?)->SIMD3<Float>?{v.map{q.act($0*scale)+SIMD3(0.4,1.2,-0.8)}}
        var result=s
        result.wrist=p(s.wrist);result.thumb=p(s.thumb);result.thumbBase=p(s.thumbBase);result.thumbKnuckle=p(s.thumbKnuckle)
        result.indexMiddle=p(s.indexMiddle);result.indexDistal=p(s.indexDistal)
        result.fingers=s.fingers.map{.init(base:p($0.base),knuckle:p($0.knuckle),tip:p($0.tip),middle:p($0.middle),distal:p($0.distal))}
        return result
    }
    struct Rig {
        var stream = KleptonHandGestureStream()
        var time = 1.0, observed = 1.0
        var hand: Int
        var suppressed = false
        var slide: KleptonSlideActionAvailability?
        var output = KleptonGestureOutput()
        mutating func step(_ s: KleptonHandSample, duplicate: Bool = false, age: Double = 0,
                           tracked: Bool = true) -> KleptonGestureOutput {
            time += 0.02
            if !duplicate { observed = time - age }
            output=stream.update(s,hand:hand,observedAt:observed,now:time,poseTracked:tracked,
                                 slideAction:slide,stickSuppressed:suppressed)
            return output
        }
        mutating func drive(_ s: KleptonHandSample, _ count: Int = 12) -> KleptonGestureOutput {
            for _ in 0..<count { _=step(s) }; return output
        }
    }
    static func defaultParity() {
        for hand in 0...1 { for scale: Float in [0.7,1,1.4] { for rotation: Float in [0,0.7,2.4] {
            for mode in [KleptonHandTriggerMode.pinch,.indexCurl] {
                var current=KleptonHandGestureStream(triggerMode:mode), old=Frozen85HandGestureStream(triggerMode:mode)
                var t=1.0,observed=1.0
                var poses=[open(hand),fist(hand),fist(hand,x:0.04),fist(hand,y:0.04),open(hand)]
                for finger in 0..<4 {var s=open(hand);s.thumb=s.fingers[finger].tip;poses += [s,open(hand)]}
                var unknown=open(hand);unknown.thumb=nil;poses += [unknown,open(hand),KleptonHandSample()]
                for (index,pose) in poses.enumerated() { for frame in 0..<12 {
                    t += 1/90
                    if frame != 7 { observed=t }
                    let sample=transformed(pose,scale:scale,rotation:rotation)
                    let slide:KleptonSlideActionAvailability? = index%4==0 ? nil:.init(available:index%4==1,epoch:UInt64(index/4))
                    let a=current.update(sample,hand:hand,observedAt:observed,now:t,poseTracked:sample.tracked,slideAction:slide)
                    let b=old.update(sample,hand:hand,observedAt:observed,now:t,poseTracked:sample.tracked,slideAction:slide)
                    check(same(a,b) && current.handScale.bitPattern==old.handScale.bitPattern &&
                          current.selectedPinchFinger==old.selectedPinchFinger && current.hasCurrentPose==old.hasCurrentPose,
                          "default false must exactly match frozen85 stateful output/calibration")
                    parity += 1
                }}
            }
        }}}
    }
    static func transitionAndRecovery() {
        for hand in 0...1 {
            var r=Rig(hand:hand);_=r.drive(open(hand));_=r.drive(fist(hand));let moved=r.drive(fist(hand,x:0.04))
            check(moved.stick.x>0.9 && moved.grip==1,"old support posture establishes movement witness")
            r.suppressed=true
            let stopped=r.step(fist(hand,x:0.04),duplicate:true)
            check(noStick(stopped) && stopped.grip==moved.grip && stopped.primary==moved.primary &&
                  stopped.secondary==moved.secondary && stopped.trigger==moved.trigger,
                  "suppression stops cached stick immediately without resetting other channels")
            for _ in 0..<12 {let v=r.step(fist(hand,x:0.04));check(noStick(v)&&v.grip==1,"suppressed support grip persists")}
            _=r.drive(open(hand)) // even real neutral during suppression cannot prearm exit
            r.suppressed=false
            _=r.step(fist(hand),duplicate:true)
            for _ in 0..<12 {check(noStick(r.step(fist(hand,x:0.04))),"held contact after suppression exit cannot resume movement")}
            var missing=fist(hand);missing.thumb=nil
            _=r.drive(missing)
            for _ in 0..<12 {check(noStick(r.step(fist(hand,x:0.04))),"missing geometry cannot count as neutral")}
            _=r.drive(open(hand));let centered=r.drive(fist(hand))
            check(centered.stickTouched&&centered.stick == .zero,"new genuine neutral plus dwell rearms at current center")
            check(r.drive(fist(hand,x:0.04)).stick.x>0.9,"deliberate new thumb stroke works after release")
            // An observation newer than the old sample but older than the
            // suppression release/render cutoff is not a new neutral.
            r.suppressed=true;_=r.step(fist(hand),duplicate:true)
            r.suppressed=false;_=r.step(fist(hand),duplicate:true)
            let oldObservation=r.observed
            _=r.stream.update(open(hand),hand:hand,observedAt:oldObservation+0.01,now:r.time,
                              poseTracked:true,stickSuppressed:false)
            for _ in 0..<12 {check(noStick(r.step(fist(hand,x:0.04))),"pre-release-cutoff neutral cannot rearm")}
            r.suppressed=true;_=r.step(fist(hand));r.stream.resetControls(at:r.time)
            r.suppressed=false
            for _ in 0..<12 {check(noStick(r.step(fist(hand,x:0.04))),"control reset cannot erase suppression neutral requirement")}
            _=r.drive(open(hand));_=r.drive(fist(hand));check(r.drive(fist(hand,y:0.04)).stick.y>0.9,"real neutral recovers reset fence")
            r.suppressed=true;_=r.step(fist(hand));_=r.step(fist(hand),age:0.11)
            r.suppressed=false
            for _ in 0..<12 {check(noStick(r.step(fist(hand,x:0.04))),"stale observation cannot rearm held stick")}
        }
    }
    static func channelsAndSlide() {
        for hand in 0...1 { for finger in 0..<4 {
            var r=Rig(hand:hand);_=r.drive(open(hand));r.suppressed=true
            var s=fist(hand);s.thumb=s.fingers[finger].tip
            let o=r.drive(s)
            check(o.grip==1 && noStick(o),"suppression preserves acquired grip during fingertip contact")
            check(finger==0 ? o.trigger==1:finger==1 ? o.secondary:finger==2 ? o.primary:o.menu==(hand==0),
                  "independent pinch/menu/eject/slide channel survives exclusion")
            let before=o.rawButtons(hand:hand),touch=o.rawTouches(hand:hand)
            for suppress in [false,true,false,true] {
                r.suppressed=suppress
                let held=r.step(s,duplicate:true)
                check(held.rawButtons(hand:hand)==before && held.rawTouches(hand:hand)==touch && held.grip==1,
                      "suppression transitions do not reset a held pinch latch")
            }
        }}
        for hand in 0...1 {
            var r=Rig(hand:hand);r.slide = .init(available:true,epoch:1)
            _=r.drive(open(hand));r.suppressed=true;_=r.drive(open(hand))
            var overlap=fist(hand);overlap.fingers[1].tip=overlap.thumb
            let slide=r.drive(overlap)
            check(slide.secondary&&slide.grip==1&&noStick(slide),"thumb-middle slide survives geometric stick overlap")
            r.suppressed=false
            check(r.drive(overlap).secondary&&noStick(r.output),"slide override false cannot clear raw stick-neutral fence")
            r.slide = .init(available:false,epoch:2)
            _=r.drive(fist(hand));check(noStick(r.drive(fist(hand,x:0.04))),"losing slide context cannot turn held support into movement")
            _=r.drive(open(hand));_=r.drive(fist(hand));check(r.drive(fist(hand,x:0.04)).stick.x>0.9,"raw noncontact restores ordinary movement")
            // Palm click belongs to the stick channel and must stop on an
            // exclusion edge; pinches above demonstrate independent owners.
            var click=Rig(hand:hand);_=click.drive(open(hand));var palm=open(hand);palm.thumb=SIMD3(0,0.04,0)
            check(click.drive(palm).stickClick,"existing thumb-palm inventory click baseline")
            click.suppressed=true;check(noStick(click.step(palm,duplicate:true)),"cached click stops immediately")
            click.suppressed=false;check(!click.drive(palm).stickClick,"held thumb click cannot restart without its own release")
            _=click.drive(open(hand));check(click.drive(palm).stickClick,"new observed thumb release recovers click")
        }
    }
    static func travelUnchanged() {
        for hand in 0...1 {
            var r=Rig(hand:hand);r.suppressed=true
            var ownership=KleptonTeleportInputOwnership(),intent=KleptonTeleportIntent(),begins=0,commits=0
            var point=open(hand);point.thumb=point.fingers[1].tip
            for sample in Array(repeating:open(hand),count:15)+Array(repeating:point,count:30)+Array(repeating:open(hand),count:15) {
                let raw=r.step(sample)
                let owner=ownership.update(sample,scale:r.stream.handScale,hand:hand,observedAt:r.observed,
                    now:r.time,poseTracked:true,selectedOffhand:true,context:1)
                let measured=KleptonTeleportGesture.measure(sample,scale:r.stream.handScale,
                    allowCarrying:raw.grip>=0.75 || intent.hasActiveAim)
                let result=intent.update(.init(time:r.time,observedAt:r.observed,hand:hand,context:1,
                    tracked:true,pointing:measured?.pointing ?? false,pinch:measured?.pinch,destinationAuthority:.nativeEngine,
                    competingInteraction:!owner.allowsTeleport || !(measured?.available ?? false) || raw.menu || raw.primary ||
                        raw.trigger>=0.75 || r.stream.selectedPinchFinger.map{$0 != 1} == true))
                if result.event == .began { begins += 1 }
                if result.event == .committed { commits += 1 }
            }
            check(begins==1&&commits==1,"stick exclusion preserves point travel gesture/intent sequence")
        }
    }
    static func sinkRows(_ path: String) throws {
        var rows=[String]()
        for hand in 0...1 {
            var r=Rig(hand:hand);_=r.drive(open(hand));_=r.drive(fist(hand));_=r.drive(fist(hand,x:0.04))
            r.suppressed=true
            for (name,s) in [("suppressed-x",fist(hand,x:0.04)),("suppressed-y",fist(hand,y:0.04))] {
                let v=r.drive(s);check(noStick(v)&&v.grip==1,"suppressed native witness retains grip")
                rows.append("\(name) \(hand) \(v.rawButtons(hand:hand)) \(v.rawTouches(hand:hand)) \(v.trigger) \(v.grip) \(v.stick.x) \(v.stick.y)")
            }
            r.suppressed=false;let v=r.drive(fist(hand,x:0.04));check(noStick(v),"context exit native witness stays zero until neutral")
            rows.append("exit-held \(hand) \(v.rawButtons(hand:hand)) \(v.rawTouches(hand:hand)) \(v.trigger) \(v.grip) \(v.stick.x) \(v.stick.y)")
        }
        try (rows.joined(separator:"\n")+"\n").write(toFile:path,atomically:true,encoding:.utf8)
    }
    static func main() throws {
        defaultParity();transitionAndRecovery();channelsAndSlide();travelUnchanged()
        if CommandLine.arguments.count>1 {try sinkRows(CommandLine.arguments[1])}
        print("\(checks) focused stick exclusion checks; \(parity) exact frozen85 default-path observations. Synthetic host controls; no headset/slide-contact acceptance.")
    }
}
