import Foundation

@main enum FireTraceFrameTests {
    typealias Capture=KleptonPewTraceCapture
    typealias Frame=KleptonFireTraceFrame
    static var checks=0
    static func check(_ value:Bool,_ message:String) {checks+=1;if !value {fatalError(message)}}
    static func main()throws {
        let root=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(UUID().uuidString)
        let identity=KleptonPewTrace.Identity(sourceSHA256:String(repeating:"a",count:64),
            settingsSHA256:String(repeating:"b",count:64),build:"frame-synthetic")
        let capture=Capture(directory:root),owner=UUID()
        var models=[KleptonPewPew(),KleptonPewPew()]
        func begin()throws {
            try capture.arm(identity:identity)
            check(capture.beginIfReady(owner:owner,initialStates:models.map{$0.traceState()},gameReady:true),"actual capture starts")
        }
        func reset(_ hand:Int,_ time:Double)->Capture.AcceptedOperation? {
            models[hand].reset(at:time)
            return capture.recordReset(owner:owner,hand:hand,time:time,reason:"frame_fixture",after:models[hand].traceState())
        }
        func update(_ hand:Int,_ time:Double)->Capture.AcceptedOperation? {
            let sample=KleptonHandSample()
            let out=models[hand].update(sample,side:hand,scale:1,observedAt:time,now:time,context:1)
            return capture.recordUpdate(owner:owner,hand:hand,sample:sample,side:hand,scale:1,
                observedAt:time,now:time,context:1,output:out,after:models[hand].traceState())
        }
        try begin()
        for hand in 0...1 {
            let r1=reset(hand,1)!,r2=reset(hand,2)!,u=update(hand,3)!,r3=reset(hand,4)!
            var frame=Frame(owner:owner,hand:hand)
            check(frame.snapshot().primary==nil && frame.snapshot().attempted==0,"new frame inherits no prior operation")
            frame.didExecute(.inputRevision,accepted:r1)
            frame.didExecute(.weaponRole,accepted:r2)
            frame.didExecute(.update,accepted:u)
            let invalidate=frame.snapshot()
            check(invalidate.primary==u && invalidate.overrideReset==nil,"invalidation snapshot uses earlier update, no future reset")
            check(invalidate.inputRevision==r1 && invalidate.weaponRole==r2,"two pre-update resets retained independently")
            frame.didExecute(.overrideReset,accepted:r3)
            let publish=frame.snapshot()
            check(publish.primary==r3 && publish.update==u,"post-cancellation neutral publication retains update and later override")
            check(invalidate.primary==u && invalidate.attempted==7,"later mutation cannot rewrite earlier snapshot")
            check(publish.attempted==15 && publish.rejected==0 && !publish.chronologyInvalid,"all four executed slots remain explicit")
            for (slot,tag) in zip(Frame.Slot.allCases,[r1,r2,u,r3]) {
                check(publish.reference(slot)==tag,"slot identifies exact accepted operation")
            }
            var failedUpdate=Frame(owner:owner,hand:hand)
            failedUpdate.didExecute(.inputRevision,accepted:r1)
            failedUpdate.didExecute(.update,accepted:nil)
            check(failedUpdate.snapshot().primary==nil && failedUpdate.snapshot().inputRevision==r1,"failed update never falls back to old reset")
            check(failedUpdate.snapshot().rejected==4,"failed acceptance distinguished from unexecuted slot")
            var failedReset=Frame(owner:owner,hand:hand)
            failedReset.didExecute(.update,accepted:u)
            failedReset.didExecute(.overrideReset,accepted:nil)
            check(failedReset.snapshot().primary==nil && failedReset.snapshot().update==u,"failed override never attributes neutral input to old update")
            var neutralInvalidation=Frame(owner:owner,hand:hand)
            neutralInvalidation.didExecute(.update,accepted:u)
            check(neutralInvalidation.snapshot().attempted==4,"already-neutral invalidation does not invent a reset")
            var wrongHand=Frame(owner:owner,hand:1-hand)
            wrongHand.didExecute(.update,accepted:u)
            check(wrongHand.snapshot().primary==nil && wrongHand.snapshot().rejected==4,"other-hand operation cannot become basis")
            var wrongOwner=Frame(owner:UUID(),hand:hand)
            wrongOwner.didExecute(.update,accepted:u)
            check(wrongOwner.snapshot().primary==nil,"other renderer cannot supply provenance")
            var wrongKind=Frame(owner:owner,hand:hand)
            wrongKind.didExecute(.update,accepted:r1)
            check(wrongKind.snapshot().primary==nil,"reset cannot be presented as an update")
            var backwards=Frame(owner:owner,hand:hand)
            backwards.didExecute(.update,accepted:u)
            backwards.didExecute(.weaponRole,accepted:r2)
            check(backwards.snapshot().chronologyInvalid && backwards.snapshot().primary==nil,"out-of-order producer API usage fails association only")
            backwards.didExecute(.overrideReset,accepted:r3)
            check(backwards.snapshot().primary==nil,"later valid tag cannot erase invalid chronology")
            var duplicate=Frame(owner:owner,hand:hand)
            duplicate.didExecute(.inputRevision,accepted:r1)
            duplicate.didExecute(.inputRevision,accepted:r1)
            check(duplicate.snapshot().chronologyInvalid && duplicate.snapshot().primary==nil,"duplicate slot is explicit invalid chronology")
            check(duplicate.snapshot().inputRevision==nil,"duplicate cannot expose earlier slot value as the later call")
            var backwardsSequence=Frame(owner:owner,hand:hand)
            backwardsSequence.didExecute(.inputRevision,accepted:r2)
            backwardsSequence.didExecute(.weaponRole,accepted:r1)
            check(backwardsSequence.snapshot().chronologyInvalid && backwardsSequence.snapshot().primary==nil,"same-session reverse sequence is not a causal join")
            var reused=Frame(owner:owner,hand:hand)
            reused.didExecute(.inputRevision,accepted:r1)
            reused.didExecute(.weaponRole,accepted:r1)
            check(reused.snapshot().chronologyInvalid,"same operation cannot label two resets")
        }
        let old=update(0,5)!,oldReset=reset(0,5.5)!
        check(capture.finish(waitTimeout:2),"old recording drains")
        try begin()
        let newReset=reset(0,5.8)!,current=update(0,6)!
        var newSession=Frame(owner:owner,hand:0)
        newSession.didExecute(.update,accepted:current)
        check(current.sessionID != old.sessionID && newReset.sequence==1,"new session has independent sequence namespace")
        check(newSession.snapshot().primary==current && newSession.snapshot().inputRevision==nil,"new frame never inherits old session refs")
        var retiredReturn=Frame(owner:owner,hand:0)
        retiredReturn.didExecute(.inputRevision,accepted:oldReset)
        retiredReturn.didExecute(.weaponRole,accepted:newReset)
        retiredReturn.didExecute(.update,accepted:old)
        check(retiredReturn.snapshot().chronologyInvalid && retiredReturn.snapshot().primary==nil,
              "A reset -> B reset -> cached A update cannot reactivate an old session")
        check(retiredReturn.snapshot().update==nil && retiredReturn.snapshot().rejected==4,
              "retired-session return records refusal without supplied old update")
        var forward=Frame(owner:owner,hand:0)
        forward.didExecute(.inputRevision,accepted:oldReset)
        forward.didExecute(.weaponRole,accepted:newReset)
        forward.didExecute(.update,accepted:current)
        check(!forward.snapshot().chronologyInvalid && forward.snapshot().primary==current,
              "one forward session transition remains explicit for independent epoch qualification")
        _=capture.finish(waitTimeout:2)
        newSession.didExecute(.overrideReset,accepted:reset(0,7))
        check(newSession.snapshot().primary==nil,"actual post-stop recorder refusal clears basis")
        // These snapshots do not grant native epoch ownership. The session
        // adapter separately rejects stopped/foreign/rearmed session tokens.
        check(!newSession.snapshot().chronologyInvalid,"ordinary stopped recorder is absence, not invented chronology")
        print("\(checks) frame provenance checks passed using actual capture tokens. No transport, device or shot acceptance asserted.")
    }
}
