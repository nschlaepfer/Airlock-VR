import Foundation

@main enum RoomPreviewEpochTests {
    static var checks=0,failures=0
    static func check(_ value:Bool,_ why:String) {
        checks+=1;if !value{failures+=1;print("FAIL: \(why)")}
    }
    static func main() {
        for endedWithoutBegin in [false,true] {
            let epoch=KleptonRoomPreviewEpoch(),start=epoch.current
            check(epoch.accepts(start),"new preview can deliver its current map")
            if !endedWithoutBegin {
                epoch.recenter(began:true)
                check(!epoch.accepts(start),"origin change rejects prior scan")
                check(!epoch.accepts(epoch.current),"fade rejects even newly built map")
                let began=epoch.current;epoch.recenter(began:true)
                check(epoch.current==began,"duplicate begin does not keep changing the context")
            }
            let inFlight=epoch.current
            epoch.recenter(began:false)
            check(!epoch.accepts(start) && !epoch.accepts(inFlight),"end fences maps started before or during fade, including missed begin")
            let recovered=epoch.current
            check(epoch.accepts(recovered),"current scan can restore preview after end")
            // Model a scanner acceptance followed by queued main-actor delivery.
            let queued=epoch.current
            check(epoch.accepts(queued),"scanner initially accepts current result")
            epoch.recenter(began:true);epoch.recenter(began:false)
            check(!epoch.accepts(queued),"UI recheck rejects previously accepted result after newer recenter")
            check(!epoch.accepts(queued),"same fence rejects stale unavailable/error callback")
            check(epoch.accepts(epoch.current),"fresh result remains eligible after stale UI callbacks")
            let stopCandidate=epoch.current;epoch.stop()
            check(!epoch.accepts(stopCandidate) && !epoch.accepts(epoch.current),"close invalidates queued scans")
            let closed=epoch.current;epoch.stop();epoch.recenter(began:true);epoch.recenter(began:false)
            check(epoch.current==closed && !epoch.accepts(closed),"late callbacks cannot revive closed run")
            let next=KleptonRoomPreviewEpoch()
            check(next.accepts(next.current) && !epoch.accepts(next.current),"reopening is independent from retired run even when counters repeat")
        }
        print("\(checks) preview epoch checks; \(failures) failures. No ARKit or RealityKit execution.")
        if failures>0 {exit(1)}
    }
}
