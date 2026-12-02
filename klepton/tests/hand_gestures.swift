import Foundation
import simd

@main
enum HandGestureTests {
    static var checks = 0
    static func check(_ condition: Bool, _ reason: String) {
        checks += 1
        if !condition { print("FAIL: \(reason)"); exit(1) }
    }
    static func openHand(hand: Int) -> KleptonHandSample {
        let knuckles: [SIMD3<Float>] = [SIMD3(-0.025,0.07,0), SIMD3(0,0.08,0),
                                        SIMD3(0.02,0.075,0), SIMD3(0.04,0.06,0)]
        var sample = KleptonHandSample(tracked: true, wrist: .zero, thumb: SIMD3(-0.06,0.04,0),
            indexMiddle: SIMD3(-0.025,0.085,0), indexDistal: SIMD3(-0.025,0.105,0),
            fingers: knuckles.map { .init(base: $0 * 0.5, knuckle: $0, tip: $0 + SIMD3(0,0.08,0)) })
        if hand == 0 {
            sample.thumb!.x *= -1; sample.indexMiddle!.x *= -1; sample.indexDistal!.x *= -1
            for i in 0..<4 {
                sample.fingers[i].base!.x *= -1
                sample.fingers[i].knuckle!.x *= -1
                sample.fingers[i].tip!.x *= -1
            }
        }
        return sample
    }
    static func drive(_ m: inout KleptonHandGestures, _ s: KleptonHandSample, _ h: Int,
                      _ time: inout Double, frames: Int = 10) -> KleptonGestureOutput {
        var out = KleptonGestureOutput()
        for _ in 0..<frames { time += 0.02; out = m.update(s, hand: h, at: time) }
        return out
    }
    static func row(_ name: String, _ hand: Int, _ o: KleptonGestureOutput) -> String {
        "\(name)\t\(hand)\t\(o.rawButtons(hand: hand))\t\(o.rawTouches(hand: hand))\t\(o.trigger)\t\(o.grip)\t\(o.stick.x)\t\(o.stick.y)"
    }
    static func main() throws {
        var rows: [String] = []
        check(KleptonHandTriggerMode.resolve(nil) == .pinch, "unset preference must choose pinch")
        check(KleptonHandTriggerMode.resolve("invalid") == .pinch, "invalid preference must choose pinch")
        check(KleptonHandTriggerMode.resolve("pinch") == .pinch, "explicit pinch remains pinch")
        check(KleptonHandTriggerMode.resolve("index_curl") == .indexCurl, "experimental curl requires explicit selection")
        for hand in 0...1 {
            // Regression: the shipping default must preserve the gesture that
            // was physically usable before build 11's unvalidated curl default.
            var shipping = KleptonHandGestures(), shippingTime = 1.0
            let neutral = openHand(hand: hand)
            _ = drive(&shipping, neutral, hand, &shippingTime)
            var trigger = neutral; trigger.thumb = trigger.fingers[0].tip
            check(drive(&shipping, trigger, hand, &shippingTime).trigger == 1,
                  "default mapping must retain the working pinch trigger")
            check(drive(&shipping, neutral, hand, &shippingTime).trigger == 0,
                  "default mapping must release the trigger")
            var live = KleptonHandGestureStream(), liveOutput = KleptonGestureOutput()
            for i in 0..<8 { liveOutput = live.update(neutral, hand: hand, observedAt: Double(i)*0.02, now: Double(i)*0.02, poseTracked: true) }
            for i in 8..<16 { liveOutput = live.update(trigger, hand: hand, observedAt: Double(i)*0.02, now: Double(i)*0.02, poseTracked: true) }
            check(liveOutput.trigger == 1, "render-stream default must deliver the pinch trigger")
            check(live.update(trigger, hand: hand, observedAt: 0.32, now: 0.32, poseTracked: false).trigger == 0,
                  "default render stream releases on tracking loss")
            var m = KleptonHandGestures(triggerMode: .pinch), time = 1.0
            let open = openHand(hand: hand)
            for finger in 0..<4 {
                _ = drive(&m, open, hand, &time)
                var pinched = open
                pinched.thumb = pinched.fingers[finger].tip
                let out = drive(&m, pinched, hand, &time)
                if finger == 0 { check(out.trigger == 1, "index pinch must pull trigger") }
                if finger == 1 { check(out.secondary, "middle pinch must press B/Y") }
                if finger == 2 { check(out.primary, "ring pinch must press A/X") }
                if finger == 3 { check(out.menu == (hand == 0), "little pinch menu is left only") }
                if finger == 3 && hand == 1 { check(out.stickClick, "right little pinch opens the weapon selector") }
                else { check(!out.stickClick, "face gestures must not also open inventory") }
                if finger != 0 { check(out.trigger == 0, "face gestures must not fire") }
                rows.append(row("pinch\(finger)", hand, out))
                let lost = drive(&m, .init(), hand, &time, frames: 1)
                check(lost.rawButtons(hand: hand) == 0 && lost.grip == 0 && lost.stick == .zero,
                      "tracking loss must release all channels")
                let reacquired = drive(&m, pinched, hand, &time)
                check(reacquired.rawButtons(hand: hand) == 0, "closed reacquisition must not press")
            }
            _ = drive(&m, open, hand, &time)
            var grip = open
            for i in 1...3 { grip.fingers[i].tip = (grip.fingers[i].base! + grip.fingers[i].knuckle!) * 0.5 }
            let grabbed = drive(&m, grip, hand, &time)
            check(grabbed.grip == 1 && grabbed.trigger == 0, "curl three fingers to grab without firing")
            rows.append(row("grip", hand, grabbed))
            var obscured=grip;obscured.fingers[2].tip=nil
            let briefLoss=drive(&m,obscured,hand,&time,frames:2)
            check(briefLoss.grip==1,"a short isolated finger occlusion must not drop an established grip")
            let prolongedLoss=drive(&m,obscured,hand,&time,frames:5)
            check(prolongedLoss.grip==0,"an uncertain grip cannot be held indefinitely")
            check(drive(&m, open, hand, &time).grip == 0, "open fingers release grip")
            var tucked = open
            tucked.thumb = SIMD3(0,0.04,0)
            let inventory = drive(&m, tucked, hand, &time)
            check(inventory.stickClick, "thumb to open palm must click inventory stick")
            rows.append(row("inventory", hand, inventory))
            _ = drive(&m, open, hand, &time)
            var stick = grip
            stick.fingers[0].tip = (stick.fingers[0].base! + stick.fingers[0].knuckle!) * 0.5
            let indexX: Float = hand == 0 ? 0.025 : -0.025
            stick.indexMiddle = SIMD3(indexX,0.065,0.03)
            stick.indexDistal = SIMD3(indexX,0.055,0.025)
            stick.thumb = (stick.indexMiddle! + stick.indexDistal!) * 0.5 + SIMD3(0,0,0.01)
            let centered = drive(&m, stick, hand, &time)
            check(centered.stickTouched && centered.stick == .zero, "virtual stick must start at neutral")
            stick.thumb!.x += 0.04
            let moved = drive(&m, stick, hand, &time)
            check(moved.stick.x > 0.9, "thumb stroke must reach full stick deflection")
            check(moved.trigger == 0 && !moved.primary && !moved.secondary && !moved.stickClick,
                  "virtual stick must suppress pinches and inventory click")
            rows.append(row("stick", hand, moved))
            stick.thumb!.x -= 0.08
            let opposite = drive(&m, stick, hand, &time)
            check(opposite.stick.x < -0.9, "opposite thumb stroke must reverse the stick")
            rows.append(row("sticknegative", hand, opposite))
            stick.thumb = (stick.indexMiddle! + stick.indexDistal!) * 0.5 + SIMD3(0,0.04,0.01)
            let forward = drive(&m, stick, hand, &time)
            check(forward.stick.y > 0.9, "forward thumb stroke must reach positive Y")
            rows.append(row("stickforward", hand, forward))
            stick.thumb!.y -= 0.08
            let backward = drive(&m, stick, hand, &time)
            check(backward.stick.y < -0.9, "backward thumb stroke must reach negative Y")
            rows.append(row("stickback", hand, backward))
            check(drive(&m, open, hand, &time).stick == .zero, "opening hand stops movement")
            // A pinching fingertip underneath the curled index is not a thumb
            // resting on top of the fist. This matters when grabbing and firing
            // together: the virtual stick must not swallow the trigger.
            var compound = stick
            compound.thumb = compound.fingers[0].tip
            let firedWhileGripping = drive(&m, compound, hand, &time)
            check(firedWhileGripping.grip == 1 && firedWhileGripping.trigger == 1,
                  "a grip plus fingertip pinch must fire, not enter joystick mode")
            check(!firedWhileGripping.stickTouched, "underside fingertip pinch cannot activate the stick")
            _ = drive(&m, open, hand, &time)
            var invalid = open
            invalid.thumb = SIMD3(.nan,0,0)
            check(drive(&m, invalid, hand, &time).rawButtons(hand: hand) == 0, "invalid joints cannot press")
            _ = drive(&m, open, hand, &time)
            var pinched = open; pinched.thumb = pinched.fingers[0].tip
            _ = drive(&m, pinched, hand, &time)
            time += 1
            check(drive(&m, pinched, hand, &time).trigger == 0, "frame gap must neutral-rearm")
        }
        var motion = KleptonHandMotion()
        let q = simd_quatf(angle: 0, axis: SIMD3(0,1,0))
        _ = motion.update(position: .zero, orientation: q, at: 1)
        check(motion.update(position: SIMD3(0.02,0,0), orientation: q, at: 1.02).linear.x > 0,
              "tracked hand movement must produce a velocity estimate for throws")
        check(motion.update(position: SIMD3(100,0,0), orientation: q, at: 1.04).linear == .zero,
              "pose jumps must not become throw velocity")
        motion.reset()
        check(motion.update(position: SIMD3(1,1,1), orientation: q, at: 2).linear == .zero,
              "reacquired hands start with no velocity estimate")
        // The same near-threshold gesture must behave alike for different
        // hand sizes, both sides, and arbitrary room transforms.
        for hand in 0...1 { for scale: Float in [0.7, 1, 1.4] {
            let rotation=simd_quatf(angle:0.8,axis:simd_normalize(SIMD3<Float>(1,2,3)))
            func transform(_ s:KleptonHandSample)->KleptonHandSample {
                func p(_ v:SIMD3<Float>?)->SIMD3<Float>? {v.map {rotation.act($0*scale)+SIMD3(1,-0.4,2)}}
                var result=s
                result.wrist=p(s.wrist);result.thumb=p(s.thumb)
                result.indexMiddle=p(s.indexMiddle);result.indexDistal=p(s.indexDistal)
                result.fingers=s.fingers.map{.init(base:p($0.base),knuckle:p($0.knuckle),tip:p($0.tip))}
                return result
            }
            let open=openHand(hand:hand)
            var m=KleptonHandGestures(triggerMode: .pinch),time=1.0
            for finger in 0..<4 {
                check(drive(&m,transform(open),hand,&time).rawButtons(hand:hand)==0,"scaled open hand must stay neutral")
                var pinch=open;pinch.thumb=pinch.fingers[finger].tip!+SIMD3(0,0,0.028)
                let o=drive(&m,transform(pinch),hand,&time)
                let expected=finger==0 ? o.trigger==1 : finger==1 ? o.secondary : finger==2 ? o.primary : hand==1 ? o.stickClick : o.menu
                check(expected,"normalized pinch threshold must be independent of hand size and room transform")
            }
            _=drive(&m,transform(open),hand,&time)
            var grasp=open
            for i in 1...3 {grasp.fingers[i].tip=(grasp.fingers[i].base!+grasp.fingers[i].knuckle!)*0.5+SIMD3(0,0,0.028)}
            check(drive(&m,transform(grasp),hand,&time).grip==1,"normalized grip threshold must scale with the hand")
            let learned=m.handScale
            _=drive(&m,.init(),hand,&time,frames:1)
            check(m.handScale==learned,"tracking loss must retain size calibration while releasing actions")
            _=drive(&m,transform(open),hand,&time)
            var outlier=transform(open);outlier.fingers[3].knuckle! += SIMD3(1,0,0)
            _=drive(&m,outlier,hand,&time,frames:1)
            check(abs(m.handScale-learned)<0.0001,"a bad palm joint must not resize all gesture thresholds")
            var recovering=KleptonHandGestureStream(triggerMode:.pinch)
            for _ in 0..<12 {
                time+=0.02
                _=recovering.update(transform(open),hand:hand,observedAt:time,now:time,poseTracked:true)
            }
            let calibrated=recovering.handScale
            // A temporarily missing palm joint prevents instant recalibration;
            // finger positions are still sufficient to detect a pinch.
            var partial=transform(open);partial.fingers[3].knuckle=nil
            var physicalPinch=open;physicalPinch.thumb=physicalPinch.fingers[0].tip!+SIMD3(0,0,0.028)
            var partialPinch=transform(physicalPinch);partialPinch.fingers[3].knuckle=nil
            var pressed=KleptonGestureOutput()
            for _ in 0..<8 {
                time+=0.02
                pressed=recovering.update(partialPinch,hand:hand,observedAt:time,now:time,poseTracked:true)
            }
            check(pressed.trigger==1,"calibrated pinch works before a control ownership transition")
            recovering.resetControls(at:time)
            check(recovering.handScale==calibrated,"teleport/boundary recovery must retain learned hand size")
            let cached=recovering.update(partialPinch,hand:hand,observedAt:time,now:time+0.01,poseTracked:true)
            check(cached.rawButtons(hand:hand)==0 && cached.grip==0 && cached.stick == .zero,"control reset releases cached buttons, grip and movement")
            let oldOpen=recovering.update(partial,hand:hand,observedAt:time,now:time+0.02,poseTracked:true)
            check(oldOpen.triggerDiagnostic == .openToArm,"a neutral sample from before reset cannot rearm controls")
            _=recovering.update(partialPinch,hand:hand,observedAt:time+0.04,now:time+0.04,poseTracked:true)
            check(recovering.update(partialPinch,hand:hand,observedAt:time+0.12,now:time+0.12,poseTracked:true).trigger==0,"remaining pinched through recovery cannot fire")
            _=recovering.update(partial,hand:hand,observedAt:time+0.14,now:time+0.14,poseTracked:true)
            _=recovering.update(partialPinch,hand:hand,observedAt:time+0.16,now:time+0.16,poseTracked:true)
            check(recovering.update(partialPinch,hand:hand,observedAt:time+0.24,now:time+0.24,poseTracked:true).trigger==1,"fresh open then pinch uses the same calibrated threshold after recovery")
            check(recovering.handScale==calibrated,"partial joint visibility cannot silently replace calibration")
        }}
        for hand in 0...1 {
            var stream=KleptonHandGestureStream(triggerMode: .pinch)
            let open=openHand(hand:hand)
            var closed=open;closed.thumb=closed.fingers[0].tip
            _=stream.update(open,hand:hand,observedAt:0,now:0,poseTracked:true)
            check(stream.update(closed,hand:hand,observedAt:0.02,now:0.02,poseTracked:true).trigger==0,"observation begins pinch dwell")
            check(stream.update(closed,hand:hand,observedAt:0.02,now:0.08,poseTracked:true).trigger==0,"repeated display frames cannot complete a pinch dwell")
            check(stream.update(closed,hand:hand,observedAt:0.09,now:0.09,poseTracked:true).trigger==1,"fresh sustained observations complete pinch dwell")
            check(stream.update(closed,hand:hand,observedAt:0.09,now:0.11,poseTracked:true).trigger==1,"repeated fresh observation retains established press")
            check(stream.update(closed,hand:hand,observedAt:0.09,now:0.12,poseTracked:false).trigger==0,"pose loss immediately releases cached gesture")
            check(stream.update(closed,hand:hand,observedAt:0.13,now:0.13,poseTracked:true).trigger==0,"closed pose reacquisition cannot fire")
            _=stream.update(open,hand:hand,observedAt:0.15,now:0.15,poseTracked:true)
            _=stream.update(closed,hand:hand,observedAt:0.17,now:0.17,poseTracked:true)
            check(stream.update(closed,hand:hand,observedAt:0.25,now:0.25,poseTracked:true).trigger==1,"open then close rearms observations")
            check(stream.update(closed,hand:hand,observedAt:0.25,now:0.4,poseTracked:true).trigger==0,"a stalled provider cannot hold a trigger")
            check(stream.update(closed,hand:hand,observedAt:0.41,now:0.41,poseTracked:true).trigger==0,"stale recovery requires neutral")
            check(stream.update(closed,hand:hand,observedAt:2,now:0.42,poseTracked:true).trigger==0,"bad future timestamp cannot press")
        }
        for hand in 0...1 {
            func packet(_ s:KleptonHandSample, confidence:UInt32)->KleptonHandJoints {
                var p=[Float](repeating:0,count:182)
                for i in 1..<26 {p[i*7+6]=1}
                func put(_ i:Int,_ v:SIMD3<Float>?) {
                    guard let v else {return}
                    p[i*7]=v.x;p[i*7+1]=v.y;p[i*7+2]=v.z
                }
                put(1,s.wrist);put(5,s.thumb);put(8,s.indexMiddle);put(9,s.indexDistal)
                for (f,b) in [6,11,16,21].enumerated() {
                    put(b,s.fingers[f].base);put(b+1,s.fingers[f].knuckle);put(b+4,s.fingers[f].tip)
                }
                return .init(poses:p,valid:0x03fffffe,tracked:confidence)
            }
            var mapper=KleptonHandGestures(triggerMode: .pinch),t=1.0
            let open=openHand(hand:hand)
            _=drive(&mapper,.init(joints:packet(open,confidence:0x03fffffe)),hand,&t)
            var pinch=open;pinch.thumb=pinch.fingers[0].tip
            let inferred=packet(pinch,confidence:2)
            check(inferred.valid==0x03fffffe && inferred.tracked==2,"inferred joint positions must retain their real confidence flags")
            check(drive(&mapper,.init(joints:inferred),hand,&t).trigger==1,"occluded pinch joints must still detect a deliberate pinch")
            check(drive(&mapper,.init(joints:packet(open,confidence:2)),hand,&t).trigger==0,"inferred open fingers must release the pinch")
            var grip=open
            for i in 1...3 {grip.fingers[i].tip=(grip.fingers[i].base!+grip.fingers[i].knuckle!)*0.5}
            check(drive(&mapper,.init(joints:packet(grip,confidence:2)),hand,&t).grip==1,"occluded curled fingers must retain deliberate grabs")
            var bad=inferred.poses;bad[5*7] = .nan
            let rejected=KleptonHandJoints(poses:bad,valid:inferred.valid,tracked:inferred.tracked)
            check(rejected.point(5)==nil,"invalid inferred positions must be rejected")
            check(drive(&mapper,.init(joints:rejected),hand,&t).trigger==0,"invalid inferred positions cannot fire")
            check(drive(&mapper,.init(),hand,&t).rawButtons(hand:hand)==0,"whole-hand loss must release inferred controls")
        }
        for hand in 0...1 {for kind in 0..<5 {
            let open=openHand(hand:hand)
            var closed=open
            if kind<4 {closed.thumb=closed.fingers[kind].tip}
            else {for i in 1...3 {closed.fingers[i].tip=(closed.fingers[i].base!+closed.fingers[i].knuckle!)*0.5}}
            func active(_ output:KleptonGestureOutput)->Bool {
                switch kind {case 0:return output.trigger>0;case 1:return output.secondary;case 2:return output.primary;case 3:return hand==1 ? output.stickClick:output.menu;default:return output.grip>0}
            }
            for failure in 0..<3 {
                var stream=KleptonHandGestureStream(triggerMode:.pinch)
                _=stream.update(open,hand:hand,observedAt:1,now:1,poseTracked:true)
                _=stream.update(closed,hand:hand,observedAt:1.02,now:1.02,poseTracked:true)
                check(active(stream.update(closed,hand:hand,observedAt:1.10,now:1.10,poseTracked:true)),"fixture establishes a held control")
                let scale=stream.handScale
                if failure==0 {_=stream.update(closed,hand:hand,observedAt:1.10,now:1.12,poseTracked:false)}
                else if failure==1 {_=stream.update(open,hand:hand,observedAt:1.09,now:1.12,poseTracked:true)}
                else {_=stream.update(open,hand:hand,observedAt:1.31,now:1.32,poseTracked:true)}
                let resume=failure==2 ? 1.34:1.14
                let cachedNeutral=failure==2 ? 1.31:1.11
                _=stream.update(open,hand:hand,observedAt:cachedNeutral,now:resume,poseTracked:true)
                _=stream.update(closed,hand:hand,observedAt:resume+0.02,now:resume+0.02,poseTracked:true)
                check(!active(stream.update(closed,hand:hand,observedAt:resume+0.10,now:resume+0.10,poseTracked:true)),"pre-loss neutral cannot rearm channel \(kind), hand \(hand), failure \(failure)")
                check(stream.handScale==scale,"recovery keeps learned hand calibration")
                _=stream.update(open,hand:hand,observedAt:resume+0.12,now:resume+0.12,poseTracked:true)
                _=stream.update(closed,hand:hand,observedAt:resume+0.14,now:resume+0.14,poseTracked:true)
                check(active(stream.update(closed,hand:hand,observedAt:resume+0.22,now:resume+0.22,poseTracked:true)),"fresh post-loss neutral deliberately rearms every channel")
            }
        }}
        // Airlock (Build 96): the weapon selector pinch. Held while the hand sweeps to a slot, it survives the little
        // finger dropping out for a moment, not for long; it is the weapon hand's only; reacquiring closed never clicks.
        do {
            let open = openHand(hand: 1)
            var pinch = open; pinch.thumb = pinch.fingers[3].tip
            var hidden = pinch; hidden.fingers[3].tip = nil
            var m = KleptonHandGestures(triggerMode: .pinch), time = 1.0
            _ = drive(&m, open, 1, &time)
            check(drive(&m, pinch, 1, &time).stickClick, "selector pinch held")
            check(drive(&m, hidden, 1, &time, frames: 3).stickClick, "a 60 ms hidden little finger keeps the selector open")
            check(drive(&m, pinch, 1, &time, frames: 2).stickClick, "and the pinch carries on when it is seen again")
            check(!drive(&m, hidden, 1, &time, frames: 10).stickClick, "a 200 ms loss lets the selector go")
            check(!drive(&m, pinch, 1, &time).stickClick, "reacquiring a closed pinch does not click again")
            check(!drive(&m, open, 1, &time).stickClick, "opening releases")
            check(drive(&m, pinch, 1, &time).stickClick, "a fresh pinch clicks again")
            _ = drive(&m, open, 1, &time)
            m.inventoryPinch = false
            let offHand = drive(&m, pinch, 1, &time)
            check(!offHand.stickClick && !offHand.menu, "not the weapon hand (left-handed player): the little pinch does nothing")
            var left = KleptonHandGestures(triggerMode: .pinch), leftTime = 1.0
            let leftOpen = openHand(hand: 0)
            var leftPinch = leftOpen; leftPinch.thumb = leftPinch.fingers[3].tip
            var leftHidden = leftPinch; leftHidden.fingers[3].tip = nil
            _ = drive(&left, leftOpen, 0, &leftTime)
            check(drive(&left, leftPinch, 0, &leftTime).menu, "left little pinch is still Menu")
            check(!drive(&left, leftHidden, 0, &leftTime, frames: 1).menu, "Menu keeps its instant release on a hidden finger")
        }
        if CommandLine.arguments.count > 1 {
            try (rows.joined(separator: "\n") + "\n").write(toFile: CommandLine.arguments[1], atomically: true, encoding: .utf8)
        }
        print("\(checks) hand-gesture checks passed; scripted geometry only")
    }
}
