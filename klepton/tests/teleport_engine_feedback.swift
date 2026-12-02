import Foundation
@_silgen_name("kl_feedback_test_init") func nativeInit(_ path:UnsafePointer<CChar>)->Int32
@_silgen_name("kl_feedback_test_publish") func nativePublish(_ time:Double,_ epoch:UInt64,_ phase:Int32)
@_silgen_name("kl_feedback_test_tick") func nativeTick(_ time:Double,_ active:Int32,_ connected:Int32)->Int32
@_silgen_name("kl_feedback_test_interrupted") func nativeInterrupted(_ epoch:UInt64)->Int32
@main enum TeleportEngineFeedbackTests {
    static var checks=0,failed=0
    static func check(_ ok:Bool,_ why:String) {checks+=1;if !ok {failed+=1;print("FAIL: \(why)")}}
    static func main() {
        check(CommandLine.arguments.count==2,"manifest supplied")
        guard CommandLine.arguments.count==2 else{return}
        check(CommandLine.arguments[1].withCString {nativeInit($0)}==1,"native input initialized")
        var intent=KleptonTeleportIntent(),t=10.0,epoch:UInt64=100
        var output=KleptonTeleportIntent.Output(aiming:false)
        #if ENGINE_ACK
        var latch=KleptonTeleportEngineFeedback()
        var feedback=KleptonMovementFeedback()
        var display=KleptonMovementFrame()
        #endif
        var cancelled=0,began=0,committed=0,gameData:Int32=0
        func render(_ pinch:Float,game:Bool=true,active:Int32=1,connected:Int32=1,cancel:Bool=false) {
            t+=0.02
            var observation=KleptonTeleportObservation(time:t,observedAt:t,hand:0,pinch:pinch,destinationAuthority:.nativeEngine,cancelRequested:cancel)
            #if ENGINE_ACK
            observation.engineInterrupted=latch.consume(epoch:epoch,interrupted:nativeInterrupted(epoch) != 0)
            #endif
            output=intent.update(observation)
            #if ENGINE_ACK
            display=feedback.update(room:.available,guardAllows:true,hands:2,
                teleportEnabled:true,claimsGesture:pinch>0.35,intent:output,at:t)
            #endif
            if output.event == .began {began+=1;epoch+=1}
            if output.event == .cancelled {cancelled+=1}
            if output.event == .committed {committed+=1}
            nativePublish(t,epoch,output.nativePhase)
            if game {gameData=nativeTick(t,active,connected)}
        }
        for _ in 0..<6 {render(0)}
        for _ in 0..<12 {render(1)}
        check(output.aiming && (gameData&3)==3,"frontend and game initially agree on aim")
        // Renderer and hand stream remain fresh while the game skips 400ms.
        for _ in 0..<20 {render(1,game:false)}
        gameData=nativeTick(t,1,1)
        check((gameData&1)==0,"native gap cancels instead of producing an active release")
        render(1)
        check(!output.aiming,"fresh rendering must stop advertising a cancelled native aim")
        check(output.event == .cancelled,"native interruption must produce a visible cancellation event")
        #if ENGINE_ACK
        check(output.cancellation == .engineInterrupted,"native interruption has a distinct reason")
        check(display.cue == .teleportEngineInterrupted,"the movement display identifies a native game interruption")
        let old=epoch,events=cancelled,starts=began
        for _ in 0..<20 {render(1)}
        check(cancelled==events && began==starts && !output.aiming,"same epoch reported once and closed gesture cannot rearm")
        for _ in 0..<6 {render(0)}
        for _ in 0..<12 {render(1)}
        check(epoch>old && output.aiming && (gameData&3)==3,"fresh neutral then hold starts a working new epoch")
        check(display.cue == .aim,"fresh rearm replaces old cancellation feedback")
        check(nativeInterrupted(old)==0,"old cancellation cannot poison a newer native epoch")
        for _ in 0..<8 {render(1)}
        var releases=0
        for _ in 0..<5 {render(0);if (gameData&7)==5 {releases+=1}}
        check(committed==1 && releases==1,"normal deliberate release remains exactly one active edge")
        check(nativeInterrupted(epoch)==0,"accepted release is not a cancellation")
        for _ in 0..<8 {render(0)}
        for _ in 0..<12 {render(1)}
        render(1,cancel:true)
        let userCancels=cancelled
        for _ in 0..<10 {render(1)}
        check(cancelled==userCancels,"explicit cancellation is not echoed as a second cancellation")
        // A request committed by Swift can still expire before the engine reads it.
        for _ in 0..<6 {render(0)}
        for _ in 0..<12 {render(1)}
        for _ in 0..<5 {render(0,game:false)}
        check(committed==2,"queued release originated in a real local commit")
        check(display.cue == .requested,"a queued local release is a request before the engine consumes it")
        for _ in 0..<5 {render(0,game:false)}
        gameData=nativeTick(t,1,1)
        check((gameData&1)==0,"expired request does not travel")
        render(0)
        check(output.event == .cancelled && output.cancellation == .engineInterrupted,"unconsumed requested feedback is replaced with cancellation")
        check(display.cue == .teleportEngineInterrupted,"an expired request cannot leave misleading requested feedback")
        // Cancellation from an inactive action set or disconnected controller.
        for mode in 0..<2 {
            for _ in 0..<6 {render(0)}
            for _ in 0..<12 {render(1)}
            render(1,active:mode==0 ? 0:1,connected:mode==1 ? 0:1)
            render(1)
            check(output.event == .cancelled && !output.aiming,"native availability loss is acknowledged")
            check((gameData&1)==0,"acknowledgement never fabricates a release")
        }
        var independent=KleptonTeleportEngineFeedback()
        check(!independent.consume(epoch:1,interrupted:false),"no cancellation invented")
        check(independent.consume(epoch:1,interrupted:true),"first receipt consumed")
        check(!independent.consume(epoch:1,interrupted:true),"duplicate receipt ignored")
        check(independent.consume(epoch:2,interrupted:true),"next epoch can cancel independently")
        #endif
        print("\(checks) native/Swift teleport feedback checks, \(failed) failed; no physical acceptance.")
        if failed>0 {exit(1)}
    }
}
