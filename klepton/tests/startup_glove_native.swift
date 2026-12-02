import Foundation
import RealityKit
import simd

@main @MainActor enum StartupGloveTests {
    static var checks=0
    static func check(_ ok:Bool,_ why:String) {checks+=1;if !ok {fatalError(why)}}
    static func world(_ pose:KleptonStartupGloveRig.Pose,_ parents:[Int])->[simd_float4x4] {
        var result=[simd_float4x4]()
        for i in parents.indices {result.append((parents[i]<0 ? pose.modelTransform:result[parents[i]])*pose.jointTransforms[i])}
        return result
    }
    static func matrixTests(_ document:KleptonStartupGloveRig.Document)throws {
        for hand in KleptonStartupGloveHand.allCases {
            let rig=try document.rig(hand),d=document.hands[hand.rawValue]!
            let binds=d.globalBindTransforms.map{KleptonStartupGloveRig.matrix($0)!}
            let p=rig.canonicalPoints
            let rest=rig.pose(p)!
            check(KleptonStartupGloveRig.close(rest.modelTransform,matrix_identity_float4x4),"canonical rest leaves model container unchanged")
            for (got,want) in zip(world(rest,rig.parentIndices),binds) {
                check(KleptonStartupGloveRig.close(got,want),"retargeting reconstructs authored bind roll and translation")
            }
            let index=rig.semanticNames.firstIndex(of:"indexFingerKnuckle")!,little=rig.semanticNames.firstIndex(of:"littleFingerKnuckle")!
            check((p[index].x>p[little].x)==(hand == .right),"independent anatomical handedness matches signed palm convention")
            for scale:Float in [0.7,1,1.4] {for angle:Float in [0,0.7,1.8,3.0] {
                var transform=simd_float4x4(simd_quatf(angle:angle,axis:simd_normalize(SIMD3<Float>(1,2,3))))
                for i in 0..<3 {transform[i]*=scale};transform.columns.3=SIMD4(0.4,1.1,-0.7,1)
                let observed=p.map{KleptonStartupGloveRig.position(transform*simd_float4x4(1).translated($0))}
                let pose=rig.pose(observed,palmScale:scale)!
                check(KleptonStartupGloveRig.close(pose.modelTransform,transform,tolerance:0.0003),"rigid motion and frozen fit scale do not double-transform the model")
                for (got,want) in zip(world(pose,rig.parentIndices),binds.map{transform*$0}) {
                    check(KleptonStartupGloveRig.close(got,want,tolerance:0.0003),"parent-local transforms preserve arbitrary world motion and authored bone bases")
                }
            }}
            let finger=rig.semanticNames.indices.filter{rig.semanticNames[$0].hasPrefix("indexFinger")}
            for angle:Float in [0,45,89.99,90,110,160,180] {
                let q=simd_quatf(angle:angle * .pi/180,axis:SIMD3<Float>(1,0,0))
                var posed=p
                for i in finger where i>index {posed[i]=p[index]+q.act(p[i]-p[index])}
                guard let result=rig.pose(posed) else{fatalError("finger bend must not make reference frame singular")}
                for (got,point) in zip(world(result,rig.parentIndices),posed) {
                    check(KleptonStartupGloveRig.finite(got) && simd_distance(KleptonStartupGloveRig.position(got),point)<0.0001,
                          "bent/parallel/antiparallel finger frames remain finite and meet observed joint positions")
                }
            }
            check(rig.pose(Array(p.dropLast()))==nil,"missing point refuses pose")
            var bad=p;bad[4].x = .nan;check(rig.pose(bad)==nil,"nonfinite point refuses pose")
            bad=p;bad[4]=SIMD3(9,9,9);check(rig.pose(bad)==nil,"unbounded geometry refuses pose")
            check(rig.pose(.init(repeating:.zero,count:p.count))==nil,"degenerate palm refuses pose")
        }
        let a=try document.rig(.right),b=try document.rig(.left)
        for name in a.semanticNames {
            let p=a.canonicalPoints[a.semanticNames.firstIndex(of:name)!],q=b.canonicalPoints[b.semanticNames.firstIndex(of:name)!]
            check(simd_distance(SIMD3(-p.x,p.y,p.z),q)<0.0001,"left geometry is mirrored once, without swapping finger identity")
        }
    }
    static func fittingTests(_ document:KleptonStartupGloveRig.Document)throws {
        for hand in KleptonStartupGloveHand.allCases {
            let rig=try document.rig(hand),base=rig.canonicalPoints
            let direct=[Bool](repeating:true,count:base.count)
            var fit=KleptonStartupGloveFit(rig:rig)
            let measured=base.map{$0*1.2}
            for _ in 0..<80 {_=fit.update(points:measured,directlyTracked:direct,anchorTracked:true,observedAt:1,now:1.01)}
            check(fit.measurement==nil && fit.evidenceCounts.dropFirst().allSatisfy{$0==1},"same anchor timestamp cannot accumulate fitting evidence")
            fit.resetSession()
            for i in 0..<50 {_=fit.update(points:measured,directlyTracked:.init(repeating:false,count:base.count),anchorTracked:true,observedAt:Double(i)*0.025,now:Double(i)*0.025)}
            check(fit.measurement==nil && fit.evidenceCounts.allSatisfy{$0==0},"inferred joints never calibrate shape")
            fit.resetSession();var partial=direct;partial[4]=false
            for i in 0..<40 {_=fit.update(points:measured,directlyTracked:partial,anchorTracked:true,observedAt:Double(i)*0.025,now:Double(i)*0.025)}
            check(fit.measurement==nil && fit.evidenceCounts[4]==0 && fit.evidenceCounts[1]>=24,
                  "one inferred endpoint cannot borrow calibration confidence from the rest of the hand")
            fit.resetSession()
            for i in 0..<12 {_=fit.update(points:measured,directlyTracked:direct,anchorTracked:true,observedAt:Double(i)*0.025,now:Double(i)*0.025)}
            check(fit.measurement==nil,"insufficient samples keep nominal fit")
            fit.trackingLost();check(fit.evidenceCounts.allSatisfy{$0==0},"loss/recenter discards unfinished evidence")
            for i in 20..<55 {
                var points=measured
                if i.isMultiple(of:7) {points[4]=points[3]+(points[4]-points[3])*1.3}
                _=fit.update(points:points,directlyTracked:direct,anchorTracked:true,observedAt:Double(i)*0.025,now:Double(i)*0.025)
            }
            guard let profile=fit.measurement else{fatalError("robust high-confidence observations should fit")}
            check(abs(profile.palmScale-1.2)<0.0001,"palm scale is derived from robust tracked estimates")
            let output=fit.update(points:measured,directlyTracked:direct,anchorTracked:true,observedAt:2,now:2)!
            check(output.hasMeasuredJointFit && output.surfaceShapeIsEstimated,"joint measurement is distinguished from estimated surface thickness")
            for i in 1..<base.count {
                let expected=simd_distance(measured[i],measured[rig.parentIndices[i]])
                check(abs(profile.boneLengths[i]-expected)<0.0001,"occasional outliers do not bias fitted lengths")
            }
            for i in 1...10 {
                let rotation=simd_quatf(angle:Float(i)*0.07,axis:simd_normalize(SIMD3<Float>(1,2,3)))
                let p=base.map{rotation.act($0*(i.isMultiple(of:2) ? 1.05:1.35))}
                let result=fit.update(points:p,directlyTracked:direct,anchorTracked:true,observedAt:2+Double(i)*0.025,now:2+Double(i)*0.025)!
                check(fit.measurement==profile && abs(result.palmScale-profile.palmScale)<0.0001,"completed profile does not rescale with each noisy frame")
                check((1..<base.count).allSatisfy {j in
                    abs(simd_distance(result.points[j],result.points[rig.parentIndices[j]])-profile.boneLengths[j])<0.0001
                },"rendered bone lengths actually remain frozen, not merely the stored profile")
                check((1..<base.count).allSatisfy {j in
                    let a=simd_normalize(result.points[j]-result.points[rig.parentIndices[j]])
                    let b=simd_normalize(p[j]-p[rig.parentIndices[j]])
                    return simd_distance(a,b)<0.0001
                },"fitting preserves this observation's direction without temporal prediction")
            }
            fit.trackingLost();check(fit.measurement==profile,"same-session loss/recenter retains calibrated invariant lengths")
            check(fit.update(points:measured,directlyTracked:direct,anchorTracked:false,observedAt:3,now:3)==nil,"untracked hand produces no fitted pose")
            fit.resetSession();check(fit.measurement==nil && fit.evidenceCounts.allSatisfy{$0==0},"new session/wearer cannot inherit a fit")
            var left=KleptonStartupGloveFit(rig:rig),right=KleptonStartupGloveFit(rig:rig)
            for i in 0..<32 {_=left.update(points:measured,directlyTracked:direct,anchorTracked:true,observedAt:Double(i)*0.025,now:Double(i)*0.025)}
            check(left.measurement != nil && right.measurement==nil,"one hand's evidence never fits the other")
            var outlier=base;outlier[4]=outlier[3]+(base[4]-base[3])*3
            for i in 0..<45 {_=right.update(points:outlier,directlyTracked:direct,anchorTracked:true,observedAt:Double(i)*0.025,now:Double(i)*0.025)}
            check(right.measurement==nil,"persistently outlying bone scale cannot yield a complete fit")
            right.resetSession()
            for i in 0..<65 {
                let unstable=base.map{$0*(i.isMultiple(of:2) ? 0.8:1.5)}
                _=right.update(points:unstable,directlyTracked:direct,anchorTracked:true,observedAt:Double(i)*0.025,now:Double(i)*0.025)
            }
            check(right.measurement==nil,"bimodal scale estimates cannot pass via a barely-majority zero-MAD cluster")
        }
    }
    static func lifecycleTests() {
        typealias H=KleptonStartupGloveHandoff
        var h=H();_=h.setAppActive(true)
        check(h.request(.startup)==[.openStartup(ticket:1)],"startup opens once")
        check(h.request(.startup).isEmpty,"duplicate startup request cannot open twice")
        check(h.request(.game).isEmpty,"Play waits for outstanding startup open")
        check(h.openCompleted(ticket:1,result:.opened)==[.stopAndDismissStartup(ticket:2)],"late startup success is closed before game")
        check(h.spaceDisappeared(ticket:1).isEmpty,"onDisappear does not race dismiss completion")
        check(h.dismissCompleted(ticket:2)==[.handoffReady(destination:.game,intent:2)],"game handoff only follows awaited dismissal")
        check(h.isCurrentHandoff(destination:.game,intent:2),"fresh handoff can be executed")
        check(h.openCompleted(ticket:1,result:.opened).isEmpty && h.spaceDisappeared(ticket:1).isEmpty,"stale callbacks cannot reopen startup over game")
        _=h.setAppActive(false);check(h.setAppActive(true).isEmpty,"activation does not reissue an already delivered game handoff")
        check(h.request(.startup)==[.openStartup(ticket:3)],"explicit return to launcher can reopen startup")
        _=h.openCompleted(ticket:3,result:.opened);_=h.spaceDisappeared(ticket:3)
        _=h.setAppActive(false);check(h.setAppActive(true).isEmpty,"user dismissal never creates an auto-open loop")
        var failed=H();_=failed.setAppActive(true);_=failed.request(.startup)
        _=failed.openCompleted(ticket:1,result:.failed)
        check(failed.phase == .idle && failed.desired == .closed && failed.setAppActive(true).isEmpty,"failed open leaves ordinary launcher available")
        var latest=H();_=latest.setAppActive(true);_=latest.request(.startup)
        _=latest.request(.roomPreview);_=latest.request(.game)
        _=latest.openCompleted(ticket:1,result:.opened);_=latest.request(.roomSetup)
        check(latest.dismissCompleted(ticket:2)==[.handoffReady(destination:.roomSetup,intent:4)],"latest destination wins during close")
        check(!latest.isCurrentHandoff(destination:.game,intent:3),"obsolete ready token cannot launch wrong destination")
        var background=H();_=background.setAppActive(true);_=background.request(.startup);_=background.setAppActive(false)
        check(background.openCompleted(ticket:1,result:.opened)==[.stopAndDismissStartup(ticket:2)],"background closes a late successful open")
        check(background.dismissCompleted(ticket:2).isEmpty,"background cannot reopen startup")
        check(background.setAppActive(true)==[.openStartup(ticket:3)],"foreground can restore an undismissed startup request")
        var denied=H();_=denied.setAppActive(true);_=denied.request(.startup);_=denied.openCompleted(ticket:1,result:.opened)
        check(denied.startupUnavailable(ticket:1)==[.stopAndDismissStartup(ticket:2)],"permission/asset failure requests owned-space closure")
        _=denied.request(.game)
        check(denied.dismissCompleted(ticket:2)==[.handoffReady(destination:.game,intent:3)],"glove failure cannot override a newer Play request")
        let a=UUID(),b=UUID();var lifetime=KleptonStartupGloveLifetime()
        let old=lifetime.begin(owner:a),current=lifetime.begin(owner:b)
        check(!lifetime.accepts(old) && lifetime.accepts(current),"old authorization/load callback loses ownership")
        check(!lifetime.stop(owner:a) && lifetime.accepts(current),"old view teardown cannot stop replacement")
        let again=lifetime.begin(owner:b)
        check(!lifetime.accepts(current) && lifetime.accepts(again),"same owner restart still has a distinct generation")
        check(lifetime.stop(owner:b) && !lifetime.accepts(again),"matching dismissal retires callbacks")
    }
    @MainActor final class Executor {
        var events=[String]()
        var opens=[(UInt64,CheckedContinuation<KleptonStartupGloveHandoff.OpenResult,Never>)]()
        var closes=[CheckedContinuation<Bool,Never>]()
        var roomTicket:KleptonStartupGloveDriver.RoomTicket?
        var roomOpens=[CheckedContinuation<KleptonStartupGloveHandoff.OpenResult,Never>]()
        lazy var driver=KleptonStartupGloveDriver(open:{ticket in
            self.events.append("open:\(ticket)")
            return await withCheckedContinuation {self.opens.append((ticket,$0))}
        },stop:{ticket in self.events.append("stop:\(ticket)")},dismiss:{
            self.events.append("dismiss")
            return await withCheckedContinuation {self.closes.append($0)}
        },roomChanged:{self.roomTicket=$0})
        func openRoom(_ destination:KleptonStartupGloveHandoff.Destination = .roomPreview) -> Task<KleptonStartupGloveDriver.RoomOutcome,Never> {
            Task {await driver.openRoom(destination) {
                self.events.append("room-open")
                return await withCheckedContinuation {self.roomOpens.append($0)}
            }}
        }
        func roomOpened(_ result:KleptonStartupGloveHandoff.OpenResult) {roomOpens.removeFirst().resume(returning:result)}
        func open(_ result:KleptonStartupGloveHandoff.OpenResult) {opens.removeFirst().1.resume(returning:result)}
        func close(_ result:Bool=true) {closes.removeFirst().resume(returning:result)}
    }
    static func until(_ condition:()->Bool) async {
        for _ in 0..<1000 {if condition(){return};await Task.yield()}
        check(false,"async executor failed to reach bounded expected state")
    }
    static func driverTests() async {
        for destination:KleptonStartupGloveHandoff.Destination in [.game,.roomSetup,.roomPreview] {
            let e=Executor();e.driver.setAppActive(true);e.driver.beginAutomaticStartup()
            await until{e.opens.count==1}
            check(e.driver.sessionAllowed(ticket:1),"current startup ticket can start its ARKit owner")
            var delivered:Bool?
            let task=Task {delivered=await e.driver.prepare(destination)}
            await until{e.driver.handoff.desired==destination}
            check(delivered==nil && e.closes.isEmpty,"Play/room waits for an in-flight startup opening")
            check(!e.driver.sessionAllowed(ticket:1),"a late view task cannot restart ARKit after Play/room intent")
            e.open(.opened);await until{e.closes.count==1}
            check(e.events == ["open:1","stop:1","dismiss"],"real executor stops original owner before awaiting dismissal")
            e.driver.spaceDisappeared(ticket:1)
            check(delivered==nil,"view disappearance cannot release handoff ahead of dismiss completion")
            e.close();await task.value
            check(delivered==true,"Play/room receives permission only after awaited startup close")
            e.driver.spaceDisappeared(ticket:1);e.driver.startupUnavailable(ticket:1)
            e.driver.beginAutomaticStartup();e.driver.setAppActive(false);e.driver.setAppActive(true)
            for _ in 0..<10 {await Task.yield()}
            check(e.events.count==3,"stale callbacks and foreground events never reopen startup over game/room")
        }
        for result:KleptonStartupGloveHandoff.OpenResult in [.failed,.cancelled] {
            let e=Executor();e.driver.setAppActive(true);e.driver.beginAutomaticStartup();await until{e.opens.count==1}
            let task=Task {await e.driver.prepare(.game)}
            await until{e.driver.handoff.desired == .game};e.open(result)
            check(await task.value,"failed/cancelled startup opening leaves Play available")
            check(e.events==["open:1"],"failed startup does not dismiss an unrelated space")
        }
        do {
            let e=Executor();e.driver.setAppActive(true);e.driver.beginAutomaticStartup();await until{e.opens.count==1}
            e.open(.opened);await until{e.driver.handoff.phase == .active(1)}
            e.driver.startupUnavailable(ticket:1);await until{e.closes.count==1}
            let play=Task {await e.driver.prepare(.game)};await until{e.driver.handoff.desired == .game}
            e.close();check(await play.value,"permission denial teardown still allows newer Play")
            check(e.events==["open:1","stop:1","dismiss"],"permission failure tears down once")
        }
        do {
            let e=Executor();e.driver.setAppActive(true);e.driver.beginAutomaticStartup();await until{e.opens.count==1}
            e.open(.opened);await until{e.driver.handoff.phase == .active(1)}
            let play=Task {await e.driver.prepare(.game)};await until{e.closes.count==1}
            e.close(false);check(!(await play.value),"failed dismissal never grants game opening")
            check(e.driver.handoff.phase == .active(1),"failed dismissal retains original startup ownership")
            let retry=Task {await e.driver.prepare(.game)};await until{e.closes.count==1}
            e.close();check(await retry.value,"explicit Play can retry a failed executor")
            e.driver.spaceDisappeared(ticket:1)
            check(e.events==["open:1","stop:1","dismiss","stop:1","dismiss"],"retry never targets a replacement game owner")
        }
        do {
            let e=Executor();e.driver.setAppActive(true);e.driver.beginAutomaticStartup();await until{e.opens.count==1}
            let old=Task {await e.driver.prepare(.roomPreview)};await until{e.driver.handoff.desired == .roomPreview}
            let newer=Task {await e.driver.prepare(.game)};await until{e.driver.handoff.desired == .game}
            check(!(await old.value),"newer intent retires the old waiter")
            e.open(.opened);await until{e.closes.count==1};e.close();check(await newer.value,"latest intent wins after one teardown")
        }
        do {
            let e=Executor();e.driver.setAppActive(true);e.driver.beginAutomaticStartup();await until{e.opens.count==1}
            e.driver.setAppActive(false);e.open(.opened);await until{e.closes.count==1}
            check(!e.driver.sessionAllowed(ticket:1),"background cannot start tracking from a late open")
            e.close();await until{e.driver.handoff.phase == .idle};check(e.opens.isEmpty,"background never reopens")
            e.driver.setAppActive(true);await until{e.opens.count==1}
            check(e.opens[0].0==3,"foreground restores only a still-current startup request with a new ticket")
            e.driver.spaceDisappeared(ticket:1);check(e.driver.sessionAllowed(ticket:3),"old scene disappearance cannot retire replacement")
            e.open(.cancelled);await until{e.driver.handoff.phase == .idle}
            e.driver.setAppActive(false);e.driver.setAppActive(true)
            check(e.driver.handoff.desired == .closed,"cancelled startup stays closed on foreground")
        }
        do {
            let e=Executor();e.driver.setAppActive(true);e.driver.beginAutomaticStartup();await until{e.opens.count==1}
            let play=Task {await e.driver.prepare(.game)};await until{e.driver.handoff.desired == .game}
            e.driver.setAppActive(false);check(!(await play.value),"background cancels a pending Play instead of starting later")
            e.open(.opened);await until{e.closes.count==1};e.close();await until{e.driver.handoff.phase == .idle}
            e.driver.setAppActive(true);check(e.driver.handoff.desired == .closed,"cancelled Play cannot reopen startup or game on resume")
        }
        do {
            let e=Executor();e.driver.setAppActive(true)
            check(await e.driver.prepare(.game),"direct game handoff does not require an opened startup space")
            e.driver.beginAutomaticStartup();check(e.events.isEmpty,"a late launcher task cannot open startup over game intent")
            check(await e.driver.prepare(.game),"boot-ready repeated game fence remains available without a second effect")
            check(e.driver.canProceed(.game),"current active game handoff permits the caller's operation")
            e.driver.setAppActive(false)
            check(!e.driver.canProceed(.game),"a handoff delivered before background cannot start an operation afterward")
            e.driver.setAppActive(true)
            check(await e.driver.prepare(.roomPreview),"new room intent can supersede an already delivered game handoff")
            check(!e.driver.canProceed(.game) && e.driver.canProceed(.roomPreview),"the caller recheck rejects a superseded result")
        }
        do {
            let e=Executor();e.driver.setAppActive(true);e.driver.beginAutomaticStartup();await until{e.opens.count==1}
            let play=Task {await e.driver.prepare(.game)};await until{e.driver.handoff.desired == .game}
            play.cancel();check(!(await play.value),"cancelled caller does not launch its destination")
            e.open(.opened);await until{e.closes.count==1};e.close();await until{e.driver.handoff.phase == .idle}
            check(e.driver.handoff.desired == .closed,"cancellation still drains late opening through owned teardown")
        }
    }
    static func roomRaceTests() async {
        do {
            let e=Executor();e.driver.setAppActive(false)
            check(await e.driver.reservePlay()==nil,"late permission completion in background cannot reserve Play")
            check(!(await e.driver.prepare(.game)),"new manual game prepare is refused while background")
            let room=await e.driver.openRoom(.roomPreview) {fatalError("background cannot open a room")}
            check(room.result == .cancelled && room.ticket==nil,"late room request is refused while background")
            e.driver.setAppActive(true)
            check(e.driver.playReservation==nil && e.events.isEmpty,"foreground cannot revive those refused requests")
        }
        do {
            let e=Executor();e.driver.setAppActive(true);let token=await e.driver.reservePlay()
            check(token != nil && e.driver.commitPlay(token!),"successful save sync commits the exact game owner")
            e.driver.setAppActive(false);e.driver.setAppActive(true)
            e.driver.cancelPlay(token!)
            check(e.driver.gameCommitted && e.driver.playIsCurrent(token!),"background and stale cleanup do not release committed game ownership")
            let room=await e.driver.openRoom(.roomPreview) {fatalError("surviving game cannot be replaced by a room")}
            let second=await e.driver.reservePlay()
            check(room.result == .cancelled && second==nil,"second windows cannot replace committed game after resume")
            e.driver.setAppActive(false)
            var ready:Bool?
            let boot=Task {ready=await e.driver.prepare(.game)}
            for _ in 0..<10 {await Task.yield()}
            check(ready==nil,"already committed boot waits for foreground before opening its compositor")
            e.driver.setAppActive(true);await boot.value
            check(ready==true,"committed boot resumes without admitting a new manual launch")
        }
        for destination:KleptonStartupGloveHandoff.Destination in [.roomPreview,.roomSetup] {
            let e=Executor();e.driver.setAppActive(true)
            let room=e.openRoom(destination);await until{e.roomOpens.count==1}
            let ticket=e.roomTicket!
            e.driver.registerRoomStop(ticket) {e.events.append("room-stop")}
            let play=Task {await e.driver.reservePlay()}
            await until{e.driver.handoff.desired == .game}
            check(!e.driver.canProceed(.game) && e.closes.isEmpty,"Play cannot launch over an unresolved room open")
            check(!e.driver.roomSessionAllowed(ticket),"late room view tasks cannot begin tracking after Play reservation")
            e.roomOpened(.opened);await until{e.closes.count==1}
            check(e.events==["room-open","room-stop","dismiss"],"correct room owner stops before one dismissal")
            e.driver.roomDisappeared(ticket)
            check(!e.driver.canProceed(.game),"room onDisappear cannot bypass outstanding system dismissal")
            e.close();let result=await room.value;let playOwner=await play.value
            check(result.result == .cancelled && playOwner != nil,"late room opening drains before Play becomes ready")
            check(e.driver.playIsCurrent(playOwner!),"post-save-sync caller can verify its exact launch reservation")
            let before=e.events
            check(await e.driver.closeRoom(ticket),"stale Done is harmless")
            e.driver.roomDisappeared(ticket)
            check(e.events==before && e.driver.playIsCurrent(playOwner!),"stale room callbacks cannot dismiss game or revoke launch")
        }
        for result:KleptonStartupGloveHandoff.OpenResult in [.failed,.cancelled] {
            let e=Executor();e.driver.setAppActive(true)
            let room=e.openRoom();await until{e.roomOpens.count==1}
            let play=Task {await e.driver.reservePlay()};await until{e.driver.handoff.desired == .game}
            e.roomOpened(result)
            check((await room.value).result == result,"room reports platform open failure/cancel honestly")
            let token=await play.value
            check(token != nil && e.driver.playIsCurrent(token!),"failed room opening releases the pending game reservation")
            check(e.closes.isEmpty && e.events==["room-open"],"failed room opening never dismisses another immersive space")
        }
        do {
            let e=Executor();e.driver.setAppActive(true)
            let token=await e.driver.reservePlay()
            check(token != nil,"Play reserves intent before save synchronization")
            let blocked=await e.driver.openRoom(.roomPreview) {fatalError("room action must not be called during save sync")}
            check(blocked.result == .cancelled && blocked.ticket==nil,"existing sheet and second-window room requests refuse reserved game")
            check(await e.driver.reservePlay()==nil,"a second window cannot replace a live Play reservation")
            check(e.driver.playIsCurrent(token!),"rejected competing requests preserve the first launch owner")
            e.driver.cancelPlay(token!)
            check(!e.driver.playIsCurrent(token!),"cancelled save sync cannot later invoke its start callback")
            let newer=await e.driver.reservePlay();check(newer != nil && newer != token,"a cancelled launch can be retried with a new owner")
            e.driver.cancelPlay(token!)
            check(e.driver.playIsCurrent(newer!),"old save-sync cleanup cannot cancel the newer launch")
            e.driver.setAppActive(false)
            check(!e.driver.playIsCurrent(newer!),"background revokes an already delivered pre-sync reservation")
            e.driver.setAppActive(true)
            check(!e.driver.playIsCurrent(newer!),"returning active does not revive the old save-sync callback")
        }
        do {
            let e=Executor();e.driver.setAppActive(true)
            let opened=e.openRoom();await until{e.roomOpens.count==1};let old=e.roomTicket!
            e.driver.registerRoomStop(old) {e.events.append("old-stop")}
            e.roomOpened(.opened);check((await opened.value).result == .opened,"room owns its active immersive space")
            let second=await e.driver.openRoom(.roomSetup) {fatalError("second room must not open concurrently")}
            check(second.result == .cancelled,"multiwindow request cannot replace an active room")
            let play=Task {await e.driver.reservePlay()};await until{e.closes.count==1}
            e.close(false);check(await play.value==nil,"failed room dismissal withholds game start and releases reservation")
            check(e.roomTicket==old,"failed dismissal retains room identity")
            let retry=Task {await e.driver.reservePlay()};await until{e.closes.count==1};e.close()
            let token=await retry.value;check(token != nil,"Play can retry room teardown")
            e.driver.cancelPlay(token!)
            let next=e.openRoom(.roomSetup);await until{e.roomOpens.count==1};let current=e.roomTicket!
            check(current != old,"next room has a new immutable owner ticket")
            let count=e.events.count
            check(await e.driver.closeRoom(old),"old Done may close its sheet without touching a new room")
            e.driver.roomDisappeared(old)
            check(e.events.count==count && e.driver.roomSessionAllowed(current),"stale callbacks preserve the replacement room session")
            e.roomOpened(.cancelled);_=await next.value
        }
        do {
            let e=Executor();e.driver.setAppActive(true)
            let opened=e.openRoom();await until{e.roomOpens.count==1};let ticket=e.roomTicket!
            e.driver.registerRoomStop(ticket) {e.events.append("room-stop")}
            let play=Task {await e.driver.reservePlay()};await until{e.driver.handoff.desired == .game}
            e.driver.setAppActive(false);check(await play.value==nil,"background cancels waiting Play while room opening is unresolved")
            e.roomOpened(.opened);await until{e.closes.count==1}
            check(e.events==["room-open","room-stop","dismiss"],"background and superseded Play share one owned dismissal")
            e.close();check((await opened.value).result == .cancelled,"late room success is drained in background")
            e.driver.setAppActive(true)
            check(e.roomTicket==nil && e.driver.playReservation==nil,"no room or game auto-reopens after cancelled transition")
        }
        do {
            let e=Executor();e.driver.setAppActive(true)
            let opened=e.openRoom();await until{e.roomOpens.count==1};let ticket=e.roomTicket!
            let play=Task {await e.driver.reservePlay()};await until{e.driver.handoff.desired == .game}
            play.cancel();check(await play.value==nil,"cancelled launch task loses its reservation")
            e.driver.roomDisappeared(ticket)
            e.roomOpened(.opened)
            check((await opened.value).result == .cancelled,"manual disappearance while opening does not fabricate occupancy")
            check(e.closes.isEmpty && e.driver.playReservation==nil,"cancelled caller and disappeared room do not dismiss a different scene")
        }
    }
    static func automaticSurroundingsTests() async {
        // The startup owner is now the existing room preview's provider group,
        // not a hand provider. Its callback identity is the important boundary.
        for destination:KleptonStartupGloveHandoff.Destination in [.game,.roomPreview,.roomSetup] {
            let e=Executor();e.driver.setAppActive(true);e.driver.beginAutomaticStartup();await until{e.opens.count==1}
            var ownerRunning=true
            e.driver.registerStartupStop(ticket:1) {ownerRunning=false;e.events.append("world-scene-room-stop")}
            let handoff=Task {await e.driver.prepare(destination)};await until{e.driver.handoff.desired==destination}
            e.open(.opened);await until{e.closes.count==1}
            check(!ownerRunning,"startup room providers stop before target handoff")
            check(e.events==["open:1","world-scene-room-stop","stop:1","dismiss"],"registered provider stop precedes awaited system dismissal")
            check(!e.driver.canProceed(destination),"no target becomes available while startup dismissal is outstanding")
            e.close();check(await handoff.value,"game/manual room can proceed after startup room teardown")
        }
        for result:KleptonStartupGloveHandoff.OpenResult in [.failed,.cancelled] {
            let e=Executor();e.driver.setAppActive(true);e.driver.beginAutomaticStartup();await until{e.opens.count==1}
            var stopped=false;e.driver.registerStartupStop(ticket:1) {stopped=true}
            e.open(result);await until{e.driver.handoff.phase == .idle}
            check(stopped,"failed/cancelled opening retires a registered provider even before late view disappearance")
            check(e.closes.isEmpty,"failed opening does not dismiss an unrelated space")
            check(await e.driver.prepare(.game),"room opening failure leaves Play usable")
        }
        do {
            let e=Executor();e.driver.setAppActive(true);e.driver.beginAutomaticStartup();await until{e.opens.count==1}
            var stops=0;e.driver.registerStartupStop(ticket:1) {stops+=1}
            e.open(.opened);await until{e.driver.handoff.phase == .active(1)}
            e.driver.startupUnavailable(ticket:1);await until{e.closes.count==1}
            check(stops==1,"permission/start unavailable stops the exact room owner")
            e.close();await until{e.driver.handoff.phase == .idle}
            e.driver.spaceDisappeared(ticket:1)
            check(stops==1,"late disappearance cannot stop the same retired owner twice")
            check(await e.driver.reservePlay() != nil,"permission failure never disables ordinary launcher Play")
        }
        do {
            let e=Executor();e.driver.setAppActive(true);e.driver.beginAutomaticStartup();await until{e.opens.count==1}
            var first=0,second=0
            e.driver.registerStartupStop(ticket:1) {first+=1}
            e.open(.opened);await until{e.driver.handoff.phase == .active(1)}
            e.driver.setAppActive(false);await until{e.closes.count==1}
            check(first==1,"background stops startup providers before dismissal")
            e.close();await until{e.driver.handoff.phase == .idle}
            e.driver.setAppActive(true);await until{e.opens.count==1}
            e.driver.registerStartupStop(ticket:3) {second+=1}
            e.driver.spaceDisappeared(ticket:1)
            check(second==0,"late old view disappearance preserves replacement startup owner")
            var rejected=0;e.driver.registerStartupStop(ticket:1) {rejected+=1}
            check(rejected==1 && second==0,"late old owner registration is retired without replacing current callback")
            e.open(.opened);await until{e.driver.handoff.phase == .active(3)}
            let play=Task {await e.driver.prepare(.game)};await until{e.closes.count==1}
            check(second==1,"new Play stops replacement owner rather than old preview")
            e.close();check(await play.value,"replacement owner handoff remains usable")
        }
        do {
            let e=Executor();e.driver.setAppActive(true);e.driver.beginAutomaticStartup();await until{e.opens.count==1}
            let play=Task {await e.driver.prepare(.game)};await until{e.driver.handoff.desired == .game}
            var retired=0;e.driver.registerStartupStop(ticket:1) {retired+=1}
            check(retired==1 && !e.driver.sessionAllowed(ticket:1),"late startup task after Play cannot retain provider ownership")
            e.open(.opened);await until{e.closes.count==1};e.close();_=await play.value
        }
    }
    static func main() async throws {
        if CommandLine.arguments.dropFirst().first == "--integration-only" {
            lifecycleTests();await driverTests();await roomRaceTests();await automaticSurroundingsTests()
            print("\(checks) startup handoff integration checks passed. Injected platform actions; no headset/app launch.")
            return
        }
        let directory=URL(fileURLWithPath:CommandLine.arguments[1])
        let doc=try JSONDecoder().decode(KleptonStartupGloveRig.Document.self,from:Data(contentsOf:directory.appendingPathComponent("startup-glove-rig-v1.json")))
        try matrixTests(doc);try fittingTests(doc);lifecycleTests()
        let loaded=try await KleptonStartupGloveModel.loadPair(directory:directory)
        for hand in KleptonStartupGloveHand.allCases {
            let glove=loaded[hand]!,d=doc.hands[hand.rawValue]!
            check(!glove.root.isEnabled,"loaded gloves stay hidden until a valid observed pose")
            check(glove.model.jointNames==d.jointNames,"native RealityKit joint order exactly matches exported descriptor")
            var globals=[simd_float4x4]()
            for i in d.parentIndices.indices {
                globals.append((i==0 ? matrix_identity_float4x4:globals[d.parentIndices[i]])*glove.model.jointTransforms[i].matrix)
                check(KleptonStartupGloveRig.close(globals[i],KleptonStartupGloveRig.matrix(d.globalBindTransforms[i])!,tolerance:0.0003),"native loaded local transforms reconstruct exported global binds")
            }
            check(glove.apply(points:glove.rig.canonicalPoints,directlyTracked:.init(repeating:true,count:25),observedAt:1,now:1),"production native model accepts canonical tracked input")
            check(glove.root.isEnabled && !glove.hasMeasuredJointFit,"first pose is visible without claiming a measured fit")
            glove.hide();check(!glove.root.isEnabled,"tracking loss hides actual model")
            guard let material=glove.model.model?.materials.first as? PhysicallyBasedMaterial else{fatalError("PBR material missing")}
            check(material.baseColor.texture?.resource.semantic == .color,"albedo loaded with color semantics")
            check(material.roughness.texture?.resource.semantic == .scalar,"roughness loaded as scalar data rather than sRGB color")
        }
        print("\(checks) startup-glove matrix, fit, lifecycle and native asset checks passed. No headset, app launch or game input.")
    }
}

private extension simd_float4x4 {
    func translated(_ p:SIMD3<Float>)->Self {var result=self;result.columns.3=SIMD4(p,1);return result}
}
