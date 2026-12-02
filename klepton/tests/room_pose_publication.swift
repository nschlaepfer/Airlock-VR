import Foundation
import simd

// Uses the production portable room state and publication gate. The legacy
// adapter models the prior compositor's unguarded query -> publish ordering;
// no ARKit provider or native game pose is executed by this host replay.
private struct Capture:Sendable {
    var session:UInt64,generation:UInt64,origin:UInt64
}
private final class Harness:@unchecked Sendable {
    let gate=KleptonRoomPublicationGate()
    var state=KleptonRoomState()
    var token:UInt64=0
    var headWrites=0,handWrites=0,neutralWrites=0
    var order:[String]=[]
    init(automatic:Bool=true) {
        token=state.begin(game:true,renderer:true,at:1,automatic:automatic)
        state.availability(provider:true,head:true,session:token,at:1.01)
    }
    func capture()->Capture {gate.withLock{.init(session:token,generation:state.generation,origin:state.worldOriginRevision)}}
    func change(_ event:String) {
        gate.withLock {
            switch event {
            case "begin":state.worldRecenter(began:true,at:2,session:token)
            case "end":state.worldRecenter(began:false,at:2,session:token)
            case "cycle":state.worldRecenter(began:true,at:2,session:token);state.worldRecenter(began:false,at:2.01,session:token)
            case "interruption":state.recenter(session:token);state.availability(provider:true,head:false,session:token,at:2)
            case "virtual":state.recenter(session:token)
            case "renderer":state.rendererReady(false,session:token)
            case "replace":token=state.begin(game:true,renderer:true,at:2,automatic:true)
            case "stop":state.end(token)
            default:break
            }
            order.append("change")
        }
    }
    func publish(_ c:Capture,between:(()->Void)?=nil)->KleptonRoomObservationDisposition {
        let accepted={
            // These are separate native publications in the real compositor.
            self.gate.withLock {
                self.state.availability(provider:true,head:true,session:c.session,at:2.1)
                self.headWrites+=1;self.order.append("head")
            }
            between?()
            self.gate.withLock {self.handWrites+=1;self.order.append("hands")}
        }
        #if LEGACY_PUBLICATION
        accepted();return .current
        #else
        return gate.publish(check:{self.state.observationDisposition(session:c.session,
            generation:c.generation,worldOriginRevision:c.origin)},accepted:accepted,superseded:{
                self.neutralWrites+=1;self.order.append("neutral")
            })
        #endif
    }
}

@main enum RoomPosePublicationTests {
    static var checks=0,failures=0
    static func check(_ ok:Bool,_ message:String) {checks+=1;if !ok{failures+=1;print("FAIL: \(message)")}}
    static func main() {
        for automatic in [false,true] {
            for event in ["begin","end","cycle","interruption","virtual","renderer","replace","stop"] {
                let h=Harness(automatic:automatic)
                let old=h.capture();h.change(event)
                let result=h.publish(old)
                let retired=event=="replace" || event=="stop"
                check(result==(retired ? .retired:.superseded),"\(event): captured generation/session is checked")
                check(h.headWrites==0 && h.handWrites==0,"\(event): no captured poses cross transition")
                check(h.neutralWrites==(retired ? 0:1),"\(event): only the current owner may neutralize input")
                if retired {
                    // Even a caller presenting the new generation cannot act
                    // for an old session, which is a separate ownership check.
                    let newer=h.capture()
                    check(h.state.observationDisposition(session:old.session,generation:newer.generation,worldOriginRevision:newer.origin) == .retired,"old owner cannot adopt a new generation")
                } else {
                    h.gate.withLock {
                        if h.state.worldRecentering {h.state.worldRecenter(began:false,at:3,session:h.token)}
                        h.state.rendererReady(true,session:h.token)
                        h.state.availability(provider:true,head:true,session:h.token,at:3.1)
                    }
                    let fresh=h.capture();check(h.publish(fresh) == .current,"\(event): fresh frame resumes")
                    check(h.headWrites==1 && h.handWrites==1,"\(event): fresh publication remains complete")
                }
            }
        }
        let stable=Harness();let frame=stable.capture()
        check(stable.publish(frame) == .current,"stable frame accepted")
        check(stable.headWrites==1&&stable.handWrites==1&&stable.neutralWrites==0,"stable frame has no extra release")
        check(stable.state.observationDisposition(session:nil,generation:frame.generation,worldOriginRevision:frame.origin) == .retired,"missing owner cannot publish")

        // The callback attempts a mutation between head and hand publication.
        // With the production gate, it must wait until the complete synchronous
        // publication exits. Same-thread snapshots/mutations must not deadlock.
        let h=Harness(),c=h.capture(),head=DispatchSemaphore(value:0),finish=DispatchSemaphore(value:0)
        let changing=DispatchSemaphore(value:0),changed=DispatchSemaphore(value:0),group=DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            _=h.publish(c,between:{head.signal();_ = finish.wait(timeout:.now()+5)})
            group.leave()
        }
        check(head.wait(timeout:.now()+5) == .success,"publisher reaches injected boundary")
        group.enter()
        DispatchQueue.global().async {changing.signal();h.change("cycle");changed.signal();group.leave()}
        check(changing.wait(timeout:.now()+5) == .success,"lifecycle callback attempts to run")
        let interleaved=changed.wait(timeout:.now()+0.03) == .success
        check(!interleaved,"lifecycle cannot interleave head and hand publication")
        finish.signal();check(group.wait(timeout:.now()+5) == .success,"publication and callback complete without deadlock")
        check(h.order==["head","hands","change"],"complete pose batch precedes lifecycle change")
        let before=(h.headWrites,h.handWrites,h.neutralWrites)
        check(h.publish(c) == .superseded,"completed callback rejects original capture")
        check(h.headWrites==before.0&&h.handWrites==before.1&&h.neutralWrites==before.2+1,"stale batch is replaced by neutral input only")

        // Many overlapping captures/mutations stress the gate's storage and
        // recursive access, without pretending to simulate Apple sensing.
        let stress=Harness(),workers=DispatchGroup()
        for worker in 0..<4 {
            workers.enter();DispatchQueue.global().async {
                for _ in 0..<500 {
                    if worker==0 {stress.change("virtual")}
                    else {_=stress.publish(stress.capture())}
                }
                workers.leave()
            }
        }
        check(workers.wait(timeout:.now()+10) == .success,"concurrent lifecycle/publication stress completes")
        let totals=stress.gate.withLock{(stress.headWrites,stress.handWrites,stress.neutralWrites)}
        check(totals.0==totals.1,"head and hand publications stay paired")
        check(totals.0+totals.2==1500,"each current-owner attempt accepted or neutralized exactly once")
        print("\(checks) pose-publication checks; \(failures) failures.")
        if failures>0 {exit(1)}
    }
}
