import Foundation
import simd

@main enum TeleportInputOwnershipTests {
    static var checks=0
    static var reproducedOldPause=0
    static func check(_ value:Bool,_ reason:String) {checks+=1;if !value {fatalError(reason)}}
    enum Pose {case open,pointContact,bentContact,unknownContact,littleContact,ringContact,relaxedContact}
    static func sample(_ pose:Pose,side:Int=0,scale:Float=1,rotation:Float=0)->KleptonHandSample {
        let ks=[SIMD3<Float>(-0.025,0.07,0),SIMD3(0,0.08,0),SIMD3(0.02,0.075,0),SIMD3(0.045,0.06,0)]
        var fingers=ks.map{KleptonFingerSample(base:$0*0.5,knuckle:$0,tip:$0+SIMD3(0,0.08,0))}
        var thumb=SIMD3<Float>(-0.1,0.04,0)
        if pose != .open {thumb=fingers[pose == .littleContact ? 3:pose == .ringContact ? 2:1].tip!}
        if pose == .bentContact {fingers[0].tip=ks[0]+SIMD3(0.02,0.01,0)}
        if pose == .relaxedContact {for i in 2...3 {fingers[i].tip=ks[i]*0.75}}
        let q=simd_quatf(angle:rotation,axis:simd_normalize(SIMD3<Float>(1,2,3)))
        func p(_ v:SIMD3<Float>)->SIMD3<Float>{q.act(SIMD3(side==0 ? -v.x:v.x,v.y,v.z)*scale)+SIMD3(2,1,-3)}
        return .init(tracked:true,wrist:p(.zero),thumb:p(thumb),
            indexMiddle:pose == .unknownContact ? nil:p(ks[0]+SIMD3(0,0.035,0)),
            indexDistal:p(ks[0]+SIMD3(0,0.06,0)),
            fingers:fingers.map{.init(base:$0.base.map(p),knuckle:$0.knuckle.map(p),tip:$0.tip.map(p))},
            trackedJointMask:KleptonHandJoints.mask)
    }
    static func carrying(_ contact:Bool,side:Int)->KleptonHandSample {
        var s=sample(.open,side:side)
        for i in 1...3 {s.fingers[i].tip=(s.fingers[i].base!+s.fingers[i].knuckle!)/2}
        if contact {s.thumb=s.fingers[1].tip}
        return s
    }
    struct Harness {
        var stream=KleptonHandGestureStream(triggerMode:.pinch)
        var ownership=KleptonTeleportInputOwnership()
        var intent=KleptonTeleportIntent()
        var time=1.0
        var observed=1.0
        var context:UInt64=0
        var side=0
        var selected=true
        var dt=1.0/90
        var commits=0
        var begins=0
        var previousAim=false
        var previousKeptGrip=false
        mutating func step(_ sample:KleptonHandSample,enabled:Bool=true,room:Bool=true,separatePose:Bool=true,
                           duplicate:Bool=false,poseTracked:Bool=true,age:Double=0,
                           slide:KleptonSlideActionAvailability?=nil)
            -> (raw:KleptonGestureOutput,filtered:KleptonGestureOutput,owner:KleptonTeleportInputOwnership.Output,intent:KleptonTeleportIntent.Output?) {
            time+=dt;if !duplicate {observed=time-age}
            let raw=stream.update(sample,hand:side,observedAt:observed,now:time,poseTracked:poseTracked,slideAction:slide)
            let owner=ownership.update(sample,scale:stream.handScale,hand:side,observedAt:observed,
                now:time,poseTracked:poseTracked,selectedOffhand:selected,context:context)
            var filtered=owner.filtering(raw)
            var result:KleptonTeleportIntent.Output?
            if enabled && separatePose && selected {
                let gesture=KleptonTeleportGesture.measure(sample,scale:stream.handScale,
                    allowCarrying:separatePose && (raw.grip>=0.75 || intent.hasActiveAim))
                result=intent.update(.init(time:time,observedAt:observed,hand:side,context:context,
                    tracked:sample.tracked && poseTracked,pointing:gesture?.pointing ?? false,pinch:gesture?.pinch,
                    destinationAuthority:.nativeEngine,
                    competingInteraction:!room || !owner.allowsTeleport || !(gesture?.available ?? false)
                        || raw.menu || raw.primary || raw.trigger>=0.75
                        || stream.selectedPinchFinger.map{$0 != 1} == true))
                if result?.event == .began {begins+=1}
                if result?.event == .committed {commits+=1}
            } else {intent = .init()}
            if result?.aiming == true || previousAim || result?.event == .committed || result?.event == .cancelled {
                let preserveGrip=separatePose || previousKeptGrip
                filtered=filtered.reservingTeleport(preserveGrip:preserveGrip)
                if preserveGrip {stream.resetSelection(at:time)} else {stream.resetControls(at:time)}
            }
            previousKeptGrip=result?.aiming == true && (separatePose || previousKeptGrip)
            previousAim=result?.aiming == true
            return(raw,filtered,owner,result)
        }
        mutating func open(_ count:Int=12) {for _ in 0..<count {_=step(sample(.open,side:side))}}
    }
    static func main() {
        // The actual mapper emits Y for this offhand contact. Build 80 skips
        // all reservation when any readiness gate is false; keep that failing
        // old-route outcome visible rather than testing a mocked Pause bit.
        for side in 0...1 {for hz in [60,90,120] {for unavailable in 0..<4 {
            var h=Harness();h.side=side;h.dt=1/Double(hz);h.open()
            var sawRaw=false
            for _ in 0..<20 {
                let v=h.step(sample(.pointContact,side:side),enabled:unavailable==3,room:false)
                let rawBit:UInt32=side==0 ? 0x200:0x2
                if v.raw.rawButtons(hand:side)&rawBit != 0 {sawRaw=true;reproducedOldPause+=1}
                check(v.filtered.rawButtons(hand:side)&rawBit==0,"unavailable travel cannot publish shared middle menu button")
                check(v.owner.reservesMiddle,"point contact reserves independently of mode/room/bridge")
                check(v.intent?.event != .committed,"unavailable travel cannot commit")
            }
            check(sawRaw,"old route must reproduce actual middle selection")
            check(h.commits==0,"no disabled-route native commit")
        }}}
        // Native travel still follows the full existing gesture and intent
        // sequence; ownership grants no landing token or game acceptance.
        for side in 0...1 {
            var h=Harness();h.side=side;h.open()
            for _ in 0..<30 {_=h.step(sample(.pointContact,side:side))}
            check(h.begins==1,"valid observed point starts native aim")
            h.open()
            check(h.commits==1,"deliberate release requests one native commit")
            check(h.step(sample(.open,side:side),duplicate:true).intent?.nativePhase==0,"duplicate release cannot repeat commit")
        }
        // With point travel selected, even a bent index cannot accidentally
        // invoke Pause. Legacy middle Menu remains when point travel is off;
        // dedicated left little Menu is always a separate channel.
        for side in 0...1 {
            var h=Harness();h.side=side;h.open();var legacyMenu=false
            for _ in 0..<20 {
                let v=h.step(sample(.bentContact,side:side))
                check(v.owner.reservesMiddle && !v.owner.allowsTeleport && !v.filtered.secondary,"bent attempt cannot invoke Pause")
            }
            for _ in 0..<30 {check(!h.step(sample(.pointContact,side:side)).owner.allowsTeleport,"held bent contact cannot change to travel")}
            check(h.begins==0,"no travel from held bent contact")
            var legacy=Harness();legacy.side=side;legacy.selected=false;legacy.open()
            for _ in 0..<20 {legacyMenu = legacy.step(sample(.bentContact,side:side)).filtered.secondary || legacyMenu}
            check(legacyMenu,"legacy middle Menu preserved when point travel is off")
            h.open()
            var little=false,ring=false
            for _ in 0..<20 {little = h.step(sample(.littleContact,side:side)).filtered.menu || little}
            check(little == (side==0),"dedicated left little Menu unchanged")
            h.open()
            for _ in 0..<20 {ring = h.step(sample(.ringContact,side:side)).filtered.primary || ring}
            check(ring,"ring action preserved")
        }
        // An exclusive index/ring/little contact may also lie inside the
        // middle proximity radius. Let its actual mapper dwell complete before
        // beginning full travel reservation; observed action wins over aim.
        for hz in [60,90,120] {for finger in [0,2,3] {
            var h=Harness();h.dt=1/Double(hz);h.open()
            var s=sample(.open)
            s.thumb=s.fingers[finger].tip
            s.fingers[1].tip=s.thumb!+SIMD3(0.028,0,0)
            var sawAction=false
            for _ in 0..<30 {
                let v=h.step(s)
                let action=finger==0 ? v.filtered.trigger>=0.75:finger==2 ? v.filtered.primary:v.filtered.menu
                sawAction = sawAction || action
                check(v.owner.reservesMiddle,"overlapping middle proximity reserves secondary only")
                check(v.intent?.event != .began && v.intent?.event != .committed,"exclusive mapped action must beat travel dwell")
            }
            check(sawAction,"actual exclusive index/ring/little action is preserved")
            check(h.begins==0 && h.commits==0,"no travel outcome from alternate contact")
        }}
        // Reservation does not require unused-finger geometry or extension.
        // This blocks Pause, while the original travel check still rejects it.
        for missing in [false,true] {
            var h=Harness();h.open();var s=sample(.relaxedContact)
            if missing {s.fingers[2] = .init();s.fingers[3] = .init()}
            for _ in 0..<25 {
                let v=h.step(s)
                check(v.owner.reservesMiddle && !v.filtered.secondary,"unused fingers cannot leak middle Menu")
                check(v.intent?.event != .began,"ownership does not bypass full travel geometry")
            }
        }
        // Unknown pointer at contact onset cannot become either action until
        // release. Do not fabricate pointing from an already latched button.
        var unknown=Harness();unknown.open()
        for _ in 0..<12 {
            let v=unknown.step(sample(.unknownContact))
            check(v.owner.reservesMiddle && !v.owner.allowsTeleport && !v.filtered.secondary,"unknown onset suppresses Pause and travel")
        }
        for _ in 0..<20 {check(!unknown.step(sample(.pointContact)).owner.allowsTeleport,"new geometry does not transfer held unknown contact")}
        unknown.open();for _ in 0..<20 {_=unknown.step(sample(.pointContact))}
        check(unknown.begins==1,"release recovers unknown contact")
        // Point-origin contact remains reserved after index bends, room/game
        // cancellation or geometry loss, and only observed release ends it.
        for failure in 0..<7 {
            var h=Harness();h.open();for _ in 0..<20 {_=h.step(sample(.pointContact))}
            var s=sample(failure==0 ? .bentContact:failure==1 ? .unknownContact:.pointContact)
            if failure==2 {s.tracked=false}
            if failure==3 {s.thumb=nil}
            if failure==4 {s.fingers[1].tip=nil}
            if failure==5 {h.context+=1}
            let bad=h.step(s,enabled:failure != 6)
            check(bad.owner.reservesMiddle && !bad.filtered.secondary,"cancel/geometry/context must retain channel reservation")
            for _ in 0..<15 {
                let v=h.step(sample(.pointContact))
                check(v.owner.reservesMiddle && !v.filtered.secondary,"held cancelled contact stays reserved")
                check(v.intent?.event != .began && v.intent?.event != .committed,"held cancelled contact cannot restart travel")
            }
            let closed=h.step(sample(.pointContact))
            var fakeRelease=sample(.open);fakeRelease.thumb=nil
            check(h.step(fakeRelease).owner.reservesMiddle,"missing release cannot clear reservation")
            check(h.step(sample(.open),duplicate:true).owner.reservesMiddle,"duplicate cannot introduce release evidence")
            check(closed.filtered.grip==closed.raw.grip,"channel reservation preserves grip")
            check(!h.step(sample(.open)).owner.reservesMiddle,"fresh valid middle release restores channel")
        }
        // Recovery and role transitions cannot send an old offhand pinch into
        // a newly selected weapon-hand slide action, or the reverse.
        for beginSelected in [false,true] {
            var h=Harness();h.selected=beginSelected;h.open()
            for _ in 0..<15 {_=h.step(sample(.pointContact))}
            h.selected.toggle()
            for _ in 0..<15 {
                let v=h.step(sample(.pointContact),slide:.init(available:!h.selected,epoch:2))
                check(v.owner.reservesMiddle && !v.filtered.secondary && !v.owner.allowsTeleport,"role change must not transfer held contact")
            }
            h.open()
            check(!h.step(sample(.open)).owner.reservesMiddle,"role release recovers ownership")
        }
        // Unrelated weapon hand retains its real slide channel byte-for-byte.
        var weapon=Harness();weapon.selected=false;weapon.open()
        let slide=KleptonSlideActionAvailability(available:true,epoch:1)
        for _ in 0..<12 {_=weapon.step(sample(.open),slide:slide)}
        var slid=false
        for _ in 0..<20 {
            let v=weapon.step(sample(.pointContact),slide:slide)
            check(v.raw.rawButtons(hand:0)==v.filtered.rawButtons(hand:0),"unrelated weapon actions unchanged")
            slid = slid || v.filtered.secondary
        }
        check(slid,"weapon middle slide remains usable")
        // An established real mapper grip survives channel reservation, and
        // deliberate opening still releases it; no synthetic grip latch.
        var carry=Harness();carry.open()
        func carrySample(_ contact:Bool)->KleptonHandSample {
            var s=sample(.open)
            for i in 1...3 {s.fingers[i].tip=(s.fingers[i].base!+s.fingers[i].knuckle!)/2}
            if contact {s.thumb=s.fingers[1].tip}
            return s
        }
        for _ in 0..<20 {_=carry.step(carrySample(false),enabled:false)}
        check(carry.step(carrySample(false),enabled:false).raw.grip==1,"actual grip established before reservation")
        for _ in 0..<20 {
            let v=carry.step(carrySample(true),enabled:false)
            check(v.raw.grip==1 && v.filtered.grip==1 && !v.filtered.secondary,"carried grip preserved while unavailable teleport reserves middle")
        }
        check(carry.step(sample(.open),enabled:false).filtered.grip==0,"actual deliberate grip release preserved")
        // Match production carry eligibility exactly: an acquired grip OR
        // already active aim can relax unused fingers only with separate pose.
        for side in 0...1 {for hz in [60,90,120] {for readiness in 0..<4 {
            var h=Harness();h.side=side;h.dt=1/Double(hz);h.open()
            let enabled=readiness != 1,room=readiness != 2,separate=readiness != 3
            for _ in 0..<20 {_=h.step(carrying(false,side:side),enabled:enabled,room:room,separatePose:separate)}
            check(h.step(carrying(false,side:side),enabled:enabled,room:room,separatePose:separate).raw.grip==1,"carry route requires actual acquired mapper grip")
            for _ in 0..<30 {
                let v=h.step(carrying(true,side:side),enabled:enabled,room:room,separatePose:separate)
                check(v.raw.grip==1 && v.filtered.grip==1,"carry full reservation preserves held grip")
                check(!v.filtered.secondary,"carry cannot leak shared menu")
            }
            check(h.begins == (readiness==0 ? 1:0),"carrying respects room/game/separate-pose readiness")
            for _ in 0..<12 {
                let v=h.step(carrying(false,side:side),enabled:enabled,room:room,separatePose:separate)
                check(v.filtered.grip==1 && !v.filtered.secondary,"middle release retains object grip")
            }
            check(h.commits == (readiness==0 ? 1:0),"carry release issues one valid native request only when ready")
            check(h.step(sample(.open,side:side),enabled:enabled,room:room,separatePose:separate).filtered.grip==0,"carry route preserves deliberate object release")
        }}}
        for side in 0...1 {for hz in [60,90,120] {
            var h=Harness();h.side=side;h.dt=1/Double(hz);h.open()
            for _ in 0..<30 {_=h.step(sample(.pointContact,side:side))}
            check(h.begins==1,"open-finger aim established before relaxation")
            for _ in 0..<20 {
                let v=h.step(sample(.relaxedContact,side:side))
                check(v.raw.grip==0 && v.intent?.aiming==true,"active aim retains relaxed unused fingers without inventing grip")
                check(!v.filtered.secondary && !v.filtered.primary && !v.filtered.menu,"active aim reservation stays exclusive")
            }
            var release=sample(.relaxedContact,side:side);release.thumb=sample(.open,side:side).thumb
            for _ in 0..<12 {_=h.step(release)}
            check(h.commits==1,"relaxed-finger release still commits exactly once")
        }}
        for side in 0...1 {for hz in [60,90,120] {for finger in [0,2,3] {
            var h=Harness();h.side=side;h.dt=1/Double(hz);h.open()
            for _ in 0..<20 {_=h.step(carrying(false,side:side))}
            var s=carrying(false,side:side)
            s.thumb=s.fingers[finger].tip;s.fingers[1].tip=s.thumb!+SIMD3(0.028,0,0)
            var sawAction=false
            for _ in 0..<30 {
                let v=h.step(s)
                let action=finger==0 ? v.filtered.trigger>=0.75:finger==2 ? v.filtered.primary:v.filtered.menu
                sawAction = sawAction || action
                check(v.raw.grip==1 && v.filtered.grip==1,"competing contact preserves previously acquired grip")
                check(!v.filtered.secondary,"competing carry contact cannot leak shared button")
                check(v.intent?.event != .began && v.intent?.event != .committed,"exclusive carry contact beats aim dwell even without mapped button")
            }
            if side==0 || finger != 3 {check(sawAction && h.begins==0 && h.commits==0,"actual competing carry action remains usable")}
            else {check(!sawAction && h.begins==0 && h.commits==0,"unmapped right-little owner vetoes travel without inventing Menu")}
            // Switching to another exclusive finger cancels an owned aim;
            // cancellation preserves grip and never transfers held contact.
            var active=Harness();active.side=side;active.dt=1/Double(hz);active.open()
            for _ in 0..<20 {_=active.step(carrying(false,side:side))}
            for _ in 0..<30 {_=active.step(carrying(true,side:side))}
            check(active.begins==1,"carried aim starts before contact-shape change")
            var cancellations=0
            for _ in 0..<20 {
                let v=active.step(s)
                if v.intent?.event == .cancelled {cancellations+=1}
                check(v.intent?.aiming==false && v.filtered.grip==1,"exclusive alternate finger cancels active aim without dropping grip")
                check(v.filtered.trigger==0 && !v.filtered.primary && !v.filtered.menu && !v.filtered.secondary,"cancelled aim cannot transfer held contact to another action")
            }
            for _ in 0..<12 {_=active.step(carrying(false,side:side))}
            check(active.begins==1 && active.commits==0 && cancellations==1,"cancelled carried sequence cannot commit after release")
            for _ in 0..<30 {_=active.step(carrying(true,side:side))}
            for _ in 0..<12 {_=active.step(carrying(false,side:side))}
            check(active.begins==2 && active.commits==1,"fresh neutral recovers a new deliberate carried teleport")
        }}}
        // Mapper subtracts the wrist and divides points before measuring;
        // helper measures raw endpoint distance then divides. Rounding at the
        // existing release threshold must never re-route selected offhand Y/B.
        var releaseBoundaryDisagreements=0
        for side in 0...1 {for scale:Float in [0.65,0.8,1,1.2,1.5] {for angle:Float in [0,0.7,2.4] {
            var base=Harness();base.side=side
            for _ in 0..<20 {_=base.step(sample(.open,side:side,scale:scale,rotation:angle),enabled:false)}
            for _ in 0..<20 {_=base.step(sample(.pointContact,side:side,scale:scale,rotation:angle),enabled:false)}
            for direction:SIMD3<Float> in [SIMD3(1,0,0),SIMD3(0,1,0),SIMD3(0,0,1),simd_normalize(SIMD3(1,2,3))] {
                let center=Float(0.04125)*base.stream.handScale
                var radii=[center]
                var lower=center,upper=center
                for _ in 0..<64 {lower=lower.nextDown;upper=upper.nextUp;radii.append(lower);radii.append(upper)}
                for radius in radii {
                    var h=base,s=sample(.pointContact,side:side,scale:scale,rotation:angle)
                    s.thumb=s.fingers[1].tip!+direction*radius
                    let v=h.step(s,enabled:false)
                    check(v.owner.filtersMiddleChannel && !v.filtered.secondary,"selected offhand middle output is unconditionally blocked")
                    if v.raw.secondary && !v.owner.reservesMiddle {
                        releaseBoundaryDisagreements+=1
                        if releaseBoundaryDisagreements==1 {
                            print("Release boundary witness side=\(side) scale=\(scale) angle=\(angle) handScaleBits=\(h.stream.handScale.bitPattern) radiusBits=\(radius.bitPattern) thumbBits=\(s.thumb!.x.bitPattern),\(s.thumb!.y.bitPattern),\(s.thumb!.z.bitPattern)")
                        }
                    }
                }
            }
        }}}
        check(releaseBoundaryDisagreements>0,"actual normalized/raw measurement boundary discrepancy reproduced")
        print("Release boundary disagreements safely filtered: \(releaseBoundaryDisagreements)")
        // Valid inferred joints retain the pre-existing travel semantics.
        var inferred=Harness();inferred.open()
        var inferredHold=sample(.pointContact);inferredHold.trackedJointMask=0
        for _ in 0..<20 {
            let v=inferred.step(inferredHold)
            check(v.owner.reservesMiddle && v.owner.allowsTeleport,"inferred finite points retain ownership semantics")
        }
        var inferredRelease=sample(.open);inferredRelease.trackedJointMask=nil
        check(!inferred.step(inferredRelease).owner.reservesMiddle,"finite same-frame inferred release restores channel")
        // Normalize identically in translated/rotated/mirrored hand frames.
        for side in 0...1 {for scale:Float in [0.65,0.8,1,1.2,1.5] {for angle:Float in [0,0.7,2.4] {
            var own=KleptonTeleportInputOwnership()
            _=own.update(sample(.open,side:side,scale:scale,rotation:angle),scale:scale,hand:side,
                observedAt:1,now:1,poseTracked:true,selectedOffhand:true,context:0)
            let v=own.update(sample(.pointContact,side:side,scale:scale,rotation:angle),scale:scale,hand:side,
                observedAt:1.02,now:1.02,poseTracked:true,selectedOffhand:true,context:0)
            check(v.reservesMiddle && v.allowsTeleport,"scale/orientation invariant point contact")
        }}}
        // Timestamp corruption and large finite vectors never manufacture a
        // release, a menu edge or a native commit request.
        for failure in 0..<8 {
            var own=KleptonTeleportInputOwnership()
            _=own.update(sample(.open),scale:1,hand:0,observedAt:1,now:1,poseTracked:true,selectedOffhand:true,context:0)
            _=own.update(sample(.pointContact),scale:1,hand:0,observedAt:1.02,now:1.02,poseTracked:true,selectedOffhand:true,context:0)
            var s=sample(.open),observed=1.04,now=1.04,scale:Float=1
            if failure==0 {now = .nan}
            if failure==1 {observed = .infinity}
            if failure==2 {observed=0.5}
            if failure==3 {observed=2}
            if failure==4 {now=1.5}
            if failure==5 {scale = .nan}
            if failure==6 {s.thumb=SIMD3(.nan,0,0)}
            if failure==7 {s.thumb=SIMD3(Float.greatestFiniteMagnitude,0,0)}
            let v=own.update(s,scale:scale,hand:0,observedAt:observed,now:now,poseTracked:true,selectedOffhand:true,context:0)
            check(v.reservesMiddle && !v.allowsTeleport,"invalid evidence retains recovery reservation")
        }
        // Suppression is exactly channel-local even if another mapper channel
        // is simultaneously held: no synthetic grip or dropped little Menu.
        var own=KleptonTeleportInputOwnership()
        let reserved=own.update(sample(.pointContact),scale:1,hand:0,observedAt:1,now:1,poseTracked:true,selectedOffhand:true,context:0)
        let raw=KleptonGestureOutput(trigger:1,triggerClosing:true,opticalFireMode:true,opticalFire:true,
            grip:1,primary:true,secondary:true,menu:true,stickClick:true,stickTouched:true,stick:SIMD2(0.3,0.4))
        let filtered=reserved.filtering(raw)
        check(filtered.rawButtons(hand:0)==raw.rawButtons(hand:0) & ~UInt32(0x200),"only left secondary bit removed")
        check(filtered.rawTouches(hand:0)==raw.rawTouches(hand:0) & ~UInt32(0x200),"only left secondary touch removed")
        check(filtered.stick==raw.stick && filtered.grip==raw.grip && filtered.trigger==raw.trigger,"analog channels unchanged")
        print("\(checks) ownership/composed-route checks passed; \(reproducedOldPause) old shared-button publications reproduced. Host evidence only; no physical teleport acceptance.")
    }
}
