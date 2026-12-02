import Foundation
import simd

@main enum WorldRecenterTests {
    static var checks=0,failures=0
    static func check(_ value:Bool,_ message:String) {
        checks+=1;if !value {failures+=1;print("FAIL: \(message)")}
    }
    static func main() {
        let id=UUID(),matrix=matrix_identity_float4x4
        var moved=matrix;moved[3].x=2;moved[3].z = -1
        for automatic in [false,true] {
            for missedBegin in [false,true] {
                var s=KleptonRoomState(anchorID:id)
                let token=s.begin(game:true,renderer:true,at:1,automatic:automatic)
                s.availability(provider:true,head:true,session:token,at:1.01)
                if automatic {_=s.installAutomaticArea(.init(worldFromArea:matrix)!,roomID:id,expectedGeneration:s.generation,session:token)}
                else {s.observe(id:id,matrix:matrix,tracked:true,removed:false,at:1.02,session:token)}
                check(s.area != nil,"initial room ready")
                let oldGeneration=s.generation,oldRevision=s.revision
                if !missedBegin {
                    s.worldRecenter(began:true,at:2,session:token)
                    check(s.area==nil && s.availability == .positionUnavailable,"fade immediately revokes old coordinates")
                    check(s.generation>oldGeneration,"begin cancels pending intent")
                    let began=s.worldOriginRevision
                    s.worldRecenter(began:true,at:2.01,session:token)
                    check(s.worldOriginRevision==began,"repeated begin is idempotent")
                    for i in 1...4 {
                        let t=2+Double(i)*0.1
                        s.availability(provider:i != 2,head:true,session:token,at:t)
                        s.rendererReady(i != 3,session:token)
                        s.observe(id:id,matrix:matrix,tracked:true,removed:false,at:t,session:token)
                        check(!s.installAutomaticArea(.init(worldFromArea:matrix)!,roomID:id,expectedGeneration:s.generation,session:token),"scan cannot restore during fade")
                        check(!s.restoreCurrentSnapshot(id:id,matrix:matrix,tracked:true,expectedRevision:s.revision,at:t,session:token),"snapshot cannot restore during fade")
                        check(s.area==nil && s.worldRecentering,"ordinary updates cannot end recenter")
                    }
                }
                let duringGeneration=s.generation
                s.worldRecenter(began:false,at:3,session:token)
                check(s.area==nil && !s.worldRecentering,"end never reuses old map, including missed begin")
                check(s.generation>duringGeneration && s.minimumWorldObservationTime==3,"end fences in-flight scan and hand observations")
                s.availability(provider:true,head:true,session:token,at:3.01)
                s.rendererReady(true,session:token)
                s.observe(id:id,matrix:matrix,tracked:true,removed:false,at:2.9,session:token)
                check(s.area==nil,"queued old-origin anchor ignored")
                check(!s.installAutomaticArea(.init(worldFromArea:matrix)!,roomID:id,expectedGeneration:oldGeneration,session:token),"pre-begin map rejected")
                check(!s.installAutomaticArea(.init(worldFromArea:matrix)!,roomID:id,expectedGeneration:duringGeneration,session:token),"mid-fade map rejected")
                check(!s.restoreCurrentSnapshot(id:id,matrix:matrix,tracked:true,expectedRevision:oldRevision,at:3.02,session:token),"pre-begin snapshot rejected")
                if automatic {_=s.installAutomaticArea(.init(worldFromArea:moved)!,roomID:id,expectedGeneration:s.generation,session:token)}
                else {s.observe(id:id,matrix:moved,tracked:true,removed:false,at:3.02,session:token)}
                check(s.area?.worldFromArea==moved,"same physical room accepts fresh transformed coordinates")
                check(s.anchorID==id,"persistent room identity retained")
                let good=s.generation
                s.worldRecenter(began:true,at:2.5,session:token)
                s.worldRecenter(began:true,at:.nan,session:token)
                check(s.generation==good && s.area != nil,"invalid or reversed callbacks ignored")
                s.recenter(session:token)
                check(s.area?.worldFromArea==moved,"virtual recenter still preserves physical coordinates")
                let fresh=s.begin(game:true,renderer:true,at:4,automatic:automatic)
                let current=s.generation
                s.worldRecenter(began:true,at:4.1,session:token)
                s.worldRecenter(began:false,at:4.2,session:token)
                check(s.generation==current && !s.worldRecentering,"retired compositor cannot affect new session")
                s.end(fresh);let ended=s.generation
                s.worldRecenter(began:true,at:5,session:fresh)
                check(s.generation==ended,"teardown fences callback")
            }
        }
        var failed=KleptonRoomState()
        let token=failed.begin(game:true,renderer:true,at:1,automatic:true)
        failed.availability(provider:true,head:true,session:token,at:1.1)
        _=failed.invalidateAutomatic(unavailable:true,session:token)
        failed.worldRecenter(began:true,at:2,session:token)
        failed.worldRecenter(began:false,at:3,session:token)
        failed.availability(provider:true,head:true,session:token,at:3.1)
        check(failed.availability == .scanUnavailable,"recenter cannot fix sensor permission failure")
        var disabled=KleptonRoomState()
        let d=disabled.begin(game:true,renderer:true,at:1,useRoom:false,automatic:true)
        let prior=disabled.generation
        disabled.worldRecenter(began:true,at:2,session:d)
        check(disabled.generation>prior && !disabled.configured,"input epoch changes even when room mode disabled")
        check(disabled.worldRecentering,"disabled room still carries recenter phase")

        final class Target:KleptonWorldRecenterTarget {
            var events:[Bool]=[]
            func worldRecenter(began:Bool){events.append(began)}
        }
        let relay=KleptonWorldRecenterRelay(),first=Target(),second=Target()
        relay.send(began:true);relay.bind(first);relay.send(began:true)
        relay.bind(second);relay.send(began:false)
        check(first.events==[true] && second.events==[false],"relay addresses currently bound renderer")
        weak var released:Target?
        do {let transient=Target();released=transient;relay.bind(transient)}
        relay.send(began:true)
        check(released==nil,"scene relay does not retain retired compositor")
        print("\(checks) recenter checks; \(failures) failures.")
        if failures>0 {exit(1)}
    }
}
