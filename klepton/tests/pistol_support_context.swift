import Foundation
import simd

// Actual C event snapshots, synthetic event timing and valid synthetic joints.
// The support context only excludes stick; it does not establish contact or
// grant any reload/gameplay action. Frozen85 supplies no-context parity.
@main enum PistolSupportContextTests {
    typealias Guard = KleptonPistolSupportContext
    static var checks=0,reads=0,parity=0
    static func check(_ ok:Bool,_ why:String){checks+=1;if !ok{fatalError(why)}}
    static func context(weapon:Int=1,key:Int = -1,bad:Int = -1)->Guard.Context {
        .init(session:bad==6 ? 0:key==0 ? 2:1,roomGeneration:key==1 ? 2:1,
              inputRevision:key==2 ? 2:1,worldOriginRevision:key==3 ? 2:1,
              weaponHand:bad==9 ? 2:key==4 ? 1-weapon:weapon,
              actionEpoch:bad==7 ? 0:bad==8 ? UInt64.max:key==5 ? 2:1,
              teleportEpoch:key==6 ? 2:1,posesFresh:bad != 0,positionalReady:bad != 1,
              inputBlocked:bad==2,worldRecentering:bad==3,actionAvailable:bad != 4,travelActive:bad==5)
    }
    static func read(_ at:Double)->kl_hand_gameplay_context? {
        var raw=kl_hand_gameplay_context();reads+=1
        return kl_hand_gameplay_context_read(at,&raw)==1 ? raw:nil
    }
    struct Rig {
        var source:UInt64
        var model=Guard()
        var time=1.0
        var current:Guard.Context
        var output:Guard.Output?
        init(weapon:Int=1) {
            reload_context_fixture_reset();source=kl_hand_gameplay_new_source();current=context(weapon:weapon)
            check(kl_hand_gameplay_publish(source,0,time)==1,"activate actual native support source")
            _=observe(time)
        }
        @discardableResult mutating func observe(_ at:Double,rawTime:Double?=nil)->Guard.Output {
            time=at;output=model.update(read(rawTime ?? at),at:at,context:current);return output!
        }
        @discardableResult mutating func event(_ code:Int32,_ at:Double,observe:Bool=true)->Guard.Output? {
            check(kl_hand_gameplay_publish(source,code,at)==1,"actual support callback accepted")
            return observe ? self.observe(at):nil
        }
        mutating func admit()->Guard.Admission {
            let out=event(6,time+0.01)!
            check(out.excludesStick  &&  out.reason == .admitted,"fresh ordered start admits negative arbitration")
            return out.admission!
        }
        mutating func freshReadmission() {
            _=event(7,time+0.01);_=event(6,time+0.01)
            check(output!.excludesStick  &&  output!.reason == .admitted,"observed end then new start rearms context")
        }
    }
    static func lifecycle() {
        for weapon in 0...1 {
            var r=Rig(weapon:weapon)
            check(!r.output!.excludesStick && r.output!.offhand==1-weapon,"baseline gives no admitted state")
            let admitted=r.admit()
            for _ in 0..<6 {
                let same=r.observe(r.time)
                check(same.admission==admitted  &&  same.reason == .continuing,"duplicate read never renews start")
            }
            for _ in 0..<8 {
                let duplicate=r.event(6,r.time+0.02)!
                check(duplicate.admission==admitted  &&  duplicate.reason == .continuing,"duplicate callback keeps original admittedstamp")
            }
            for event:Int32 in [2,3,4] {
                let continued=r.event(event,r.time+0.02)!
                check(continued.admission==admitted,"insertion/chamber/empty do not end observed support state")
            }
            for _ in 0..<40 {
                let continued=r.event(1,r.time+0.05)!
                check(continued.admission==admitted  &&  continued.reason == .continuing,
                      "live-heartbeat support continuation retains old event time beyond350ms")
            }
            check(r.time-admitted.start.time>2,"continuation is bounded by context, not refreshed event age")
            let end=r.event(7,r.time+0.01)!
            check(!end.excludesStick  &&  end.reason == .ended,"support end retires admission")
            r.freshReadmission()
            check(!r.event(5,r.time+0.01)!.excludesStick,"clear/eject retires all support ownership")
            check(!r.event(1,r.time+0.01)!.excludesStick,"heartbeat cannot restore cleared start")
            r.freshReadmission()
        }
    }
    static func nonAdmissionAndFuture() {
        var late=Rig();_=late.event(6,1.01,observe:false)
        var unattached=Guard()
        check(!unattached.update(read(1.01),at:1.01,context:context()).excludesStick,"start in initial baseline never backcounts")
        _=late.event(6,1.02,observe:false)
        check(!unattached.update(read(1.02),at:1.02,context:context()).excludesStick,"baseline-held duplicate start doesnotadmit")
        var coalesced=Rig()
        for event:Int32 in [6,7,6] {_=coalesced.event(event,1.01,observe:false)}
        check(!coalesced.observe(1.01).excludesStick,"overwritten start/end cycle not fresh admission")
        _=coalesced.event(6,1.02)
        check(!coalesced.output!.excludesStick,"duplicate after gap doesnotrepair history")
        coalesced.freshReadmission()
        var future=Rig();_=future.event(6,1.02,observe:false)
        for _ in 0..<5 {check(!future.observe(1.01).excludesStick,"future native start never admits before clock")}
        let ready=future.observe(1.02)
        check(ready.excludesStick  &&  ready.reason == .admitted,"same-sequence future start admits once clock catchesup")
        let stamp=ready.admission
        for _ in 0..<5 {let o=future.observe(1.02);check(o.admission==stamp && o.reason == .continuing,"future start never emittedtwice")}
        var ended=Rig();_=ended.event(6,1.02,observe:false);_=ended.event(7,1.02,observe:false)
        check(!ended.observe(1.01).excludesStick && !ended.observe(1.02).excludesStick,"future start ended inbatch cannotadmit")
        var stale=Rig();_=stale.event(6,1.01,observe:false)
        _=stale.event(1,1.2,observe:false);_=stale.event(1,1.4,observe:false)
        check(!stale.observe(1.4).excludesStick,"delayed old start plus rendergap cannotadmit despite freshheartbeat")
        check(!stale.event(6,1.41)!.excludesStick,"duplicate cannotrefresh stale/baseline start")
        stale.freshReadmission()
        var lost=Rig();_=lost.admit()
        for event:Int32 in [7,6,7,6] {_=lost.event(event,1.02,observe:false)}
        check(!lost.observe(1.02).excludesStick,"active support retires on coalescedstream")
        check(!lost.event(6,1.03)!.excludesStick,"post-gap duplicate cannotrestore active interval")
        lost.freshReadmission()
    }
    static func boundaries() {
        for weapon in 0...1 {for key in 0..<7 {
            var r=Rig(weapon:weapon);_=r.admit();r.current=context(weapon:weapon,key:key)
            check(!r.observe(r.time+0.01).excludesStick,"context key retires support \(key)")
            check(!r.event(6,r.time+0.01)!.excludesStick,"held duplicate cannot enter new context")
            r.freshReadmission()
        }}
        for bad in 0..<10 {
            var r=Rig();_=r.admit();r.current=context(bad:bad)
            check(!r.observe(r.time+0.01).excludesStick,"ineligible conditionretires support \(bad)")
            r.current=context();check(!r.observe(r.time+0.01).excludesStick,"recoveryisbaseline")
            check(!r.event(6,r.time+0.01)!.excludesStick,"held recoverydoesnotadmit")
            r.freshReadmission()
        }
        for fault in 0..<8 {
            var r=Rig();_=r.admit()
            switch fault {
            case 0:
                r.source=kl_hand_gameplay_new_source();_=r.event(0,r.time+0.01)
            case 1:_=r.event(5,r.time+0.01)
            case 2:
                _=r.observe(r.time+0.4);_=r.event(1,r.time+0.01)
            case 3:_=r.observe(r.time+0.16) // valid native lease, invalid frame continuity
            case 4:_=r.observe(r.time-0.005) // actual native toleratedfuture read, backwards guard clock
            case 5:_=r.observe(r.time+0.01,rawTime:r.time)
            case 6:
                r.output=r.model.update(read(.nan),at:r.time,context:r.current)
            default:
                r.model.suspend();_=r.observe(r.time)
            }
            check(!r.output!.excludesStick,"native/clock/reset boundary retiresadmission \(fault)")
            _=r.event(1,max(r.time,1.02)+0.01)
            check(!r.output!.excludesStick,"old retainedstate cannotreplay afterboundary \(fault)")
            r.freshReadmission()
        }
    }
    static func orderedReplacement() {
        // A snapshot may retain END_A then START_B without observing either
        // separately. A future B must not preserve A across the known end.
        var future=Rig();let a=future.admit()
        _=future.event(7,1.02,observe:false);_=future.event(6,1.03,observe:false)
        check(!future.observe(1.02).excludesStick,"known end retires A before future B becomes current")
        let b=future.observe(1.03)
        check(b.reason == .admitted && b.admission!.start.sequence>a.start.sequence &&
              b.admission!.start.time==1.03,"future B acquires its own stamp after clock catches up")
        var current=Rig();let first=current.admit()
        _=current.event(7,1.02,observe:false);_=current.event(6,1.02,observe:false)
        let next=current.observe(1.02)
        check(next.reason == .admitted && next.admission!.start.sequence>first.start.sequence &&
              next.admission!.start.time==1.02,"current end/start batch replaces original admission")
        var deferred=Rig();_=deferred.event(6,1.02,observe:false)
        check(!deferred.observe(1.01).excludesStick,"A waits while future")
        _=deferred.event(7,1.03,observe:false);_=deferred.event(6,1.04,observe:false)
        check(!deferred.observe(1.02).excludesStick,"deferred A cannot admit after retained later end")
        check(!deferred.observe(1.03).excludesStick,"B still future at the actual end")
        let last=deferred.observe(1.04)
        check(last.reason == .admitted && last.admission!.start.time==1.04,
              "later B is independently admitted once current")
    }
    static func open(_ hand:Int)->KleptonHandSample {
        let k:[SIMD3<Float>]=[SIMD3(-0.025,0.07,0),SIMD3(0,0.08,0),SIMD3(0.02,0.075,0),SIMD3(0.04,0.06,0)]
        func p(_ x:SIMD3<Float>)->SIMD3<Float>{SIMD3(hand==0 ? -x.x:x.x,x.y,x.z)}
        return .init(tracked:true,wrist:.zero,thumb:p(SIMD3(-0.06,0.04,0)),indexMiddle:p(SIMD3(-0.025,0.085,0)),indexDistal:p(SIMD3(-0.025,0.105,0)),
                     fingers:k.map{.init(base:p($0*0.5),knuckle:p($0),tip:p($0+SIMD3(0,0.08,0)))})
    }
    static func fist(_ hand:Int,x:Float=0)->KleptonHandSample {
        var s=open(hand)
        for i in 0..<4{s.fingers[i].tip=(s.fingers[i].base!+s.fingers[i].knuckle!)/2}
        let ix:Float=hand==0 ? 0.025:-0.025
        s.indexMiddle=SIMD3(ix,0.065,0.03);s.indexDistal=SIMD3(ix,0.055,0.025)
        s.thumb=(s.indexMiddle!+s.indexDistal!)/2+SIMD3(x,0,0.01);return s
    }
    static func composed(_ path:String)throws {
        var rows=[String]()
        for weapon in 0...1 {for clear:Int32 in [5,7] {
            let hand=1-weapon
            var r=Rig(weapon:weapon),stream=KleptonHandGestureStream(),old=Frozen85HandGestureStream()
            func step(_ sample:KleptonHandSample,event:Int32=1)->KleptonGestureOutput {
                let out=r.event(event,r.time+0.02)!
                return stream.update(sample,hand:hand,observedAt:r.time,now:r.time,poseTracked:true,
                                     stickSuppressed:out.offhand==hand  &&  out.excludesStick)
            }
            func drive(_ sample:KleptonHandSample)->KleptonGestureOutput {
                var out=KleptonGestureOutput();for _ in 0..<12{out=step(sample)};return out
            }
            func row(_ name:String,_ v:KleptonGestureOutput) {
                rows.append("\(name) \(hand) \(v.rawButtons(hand:hand)) \(v.rawTouches(hand:hand)) \(v.trigger) \(v.grip) \(v.stick.x) \(v.stick.y)")
            }
            // Without source support evidence, the actual guard's false flag
            // leaves ordinary empty-hand mapping exactly frozen85.
            for sample in Array(repeating:open(hand),count:12)+Array(repeating:fist(hand),count:12)+Array(repeating:fist(hand,x:0.04),count:12) {
                let current=step(sample)
                let baseline=old.update(sample,hand:hand,observedAt:r.time,now:r.time,poseTracked:true)
                check(current.rawButtons(hand:hand)==baseline.rawButtons(hand:hand) && 
                      current.rawTouches(hand:hand)==baseline.rawTouches(hand:hand) && 
                      current.grip==baseline.grip && current.trigger==baseline.trigger && current.stick==baseline.stick,
                      "actual no-source-context guard preserves frozen85 controls")
                parity+=1
            }
            let admitted=step(fist(hand,x:0.04),event:6)
            check(r.output!.excludesStick && admitted.stick == .zero  &&  !admitted.stickTouched && admitted.grip==1,
                  "actual admitted support clears stick and retains grip")
            row("support-start-\(clear)",admitted)
            let held=drive(fist(hand,x:0.04))
            check(held.stick == .zero  &&  held.grip==1,"actual admitted support remains excluded")
            row("support-held-\(clear)",held)
            let released=step(fist(hand,x:0.04),event:clear)
            check(!r.output!.excludesStick && released.stick == .zero && released.grip==1,
                  "actual end/clear cannot resume alreadyheld stick")
            row("retired-held-\(clear)",drive(fist(hand,x:0.04)))
            _=drive(open(hand));_=drive(fist(hand))
            let recovered=drive(fist(hand,x:0.04))
            check(recovered.stick.x>0.9 && recovered.grip==1 && !r.output!.excludesStick,
                  "fresh real neutral allows deliberate empty-hand movement again")
            row("recovered-\(clear)",recovered)
        }}
        try (rows.joined(separator:"\n")+"\n").write(toFile:path,atomically:true,encoding:.utf8)
    }
    static func main()throws {
        lifecycle();nonAdmissionAndFuture();boundaries();orderedReplacement()
        if CommandLine.arguments.count>1{try composed(CommandLine.arguments[1])}
        print("\(checks) pistol-support guard checks; \(reads) actual C snapshots; \(parity) composed frozen85 parity frames. Synthetic callbacks/poses; no physical support/contact claim.")
    }
}
