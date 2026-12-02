import Foundation
import ARKit
import QuartzCore
import simd

// Only the anchor UUID is persisted. The portable core validates session,
// observation order and tracking availability before any area reaches the game.
final class KleptonRoomTracking: @unchecked Sendable {
    static let shared=KleptonRoomTracking()
    static let preferenceKey="roomAreaFiveFeetAnchor"
    struct Snapshot {var configured:Bool;var automatic:Bool;var area:KleptonRoomArea?;var mesh:KleptonRoomMeshMap?;var generation:UInt64;var revision:UInt64;var availability:KleptonRoomState.Availability;var worldRecentering:Bool;var worldOriginRevision:UInt64;var minimumWorldObservationTime:Double;var positionalTrackingReady:Bool;var inputTrackingRevision:UInt64}
    private let publication=KleptonRoomPublicationGate()
    private var state:KleptonRoomState
    private var mesh:KleptonRoomMeshMap?
    private init(){state = .init(anchorID:UserDefaults.standard.string(forKey:Self.preferenceKey).flatMap(UUID.init(uuidString:)))}
    private func mutate<T>(_ body:(inout KleptonRoomState)->T)->T {
        publication.withLock {
            let revision=state.revision,generation=state.generation
            let result=body(&state)
            if state.revision != revision {publish(cancel:state.generation != generation)}
            return result
        }
    }
    func anchorID()->UUID? {publication.withLock{state.anchorID}}
    func snapshot(session:UInt64?)->Snapshot {
        publication.withLock {
            let current=session.map{state.isCurrent($0)} ?? false
            return .init(configured:state.configured,automatic:state.automatic,area:current ? state.area:nil,
                         mesh:current && state.area != nil ? mesh:nil,generation:state.generation,revision:state.revision,
                         availability:current ? state.availability:state.configured ? .starting:.notConfigured,
                         worldRecentering:state.worldRecentering,worldOriginRevision:state.worldOriginRevision,
                         minimumWorldObservationTime:state.minimumWorldObservationTime,positionalTrackingReady:current && state.positionalTrackingReady,
                         inputTrackingRevision:state.inputTrackingRevision)
        }
    }
    // Keep lifecycle mutation and the whole head/hand publication on one side
    // of the transition. Reentrant snapshots/availability updates remain valid.
    @discardableResult func publishObservation(session:UInt64?,captured:Snapshot,
        accepted:()->Void,superseded:()->Void)->KleptonRoomObservationDisposition {
        publication.publish(check:{state.observationDisposition(session:session,
            generation:captured.generation,worldOriginRevision:captured.worldOriginRevision)},
            accepted:accepted,superseded:superseded)
    }
    func ifCurrentSession(_ token:UInt64?,_ body:()->Void) {
        publication.withLock {if let token,state.isCurrent(token){body()}}
    }
    @discardableResult func beginSession(game:Bool,rendererReady:Bool=false)->UInt64 {
        mutate{state in mesh=nil;return state.begin(game:game,renderer:rendererReady,at:CACurrentMediaTime(),
            useRoom:!game || KleptonHandTravel.roomModeEnabled,automatic:KleptonHandTravel.automaticRoomEnabled)}
    }
    @MainActor func disableRoomForCurrentGame(){mutate{$0.disableRoomForGame()}}
    func endSession(_ token:UInt64){mutate{$0.end(token)}}
    func availability(provider:Bool,head:Bool,session:UInt64){
        mutate{$0.availability(provider:provider,head:head,session:session,at:CACurrentMediaTime())}
    }
    func rendererReady(_ ready:Bool,session:UInt64){mutate{$0.rendererReady(ready,session:session)}}
    func recenter(session:UInt64){mutate{$0.recenter(session:session)}}
    func worldRecenter(began:Bool,session:UInt64){
        mutate {state in
            let before=state.worldOriginRevision
            state.worldRecenter(began:began,at:CACurrentMediaTime(),session:session)
            if state.worldOriginRevision != before {mesh=nil}
        }
    }
    @MainActor @discardableResult func save(_ anchor:WorldAnchor,at time:Double,session:UInt64)->Bool {
        let accepted=mutate { current in
            var candidate=current
            guard anchor.isTracked,candidate.configure(anchor.id,session:session) else{return false}
            candidate.observe(id:anchor.id,matrix:anchor.originFromAnchorTransform,tracked:true,removed:false,at:time,session:session)
            guard candidate.area != nil else{return false}
            current=candidate
            return true
        }
        if accepted {UserDefaults.standard.set(anchor.id.uuidString,forKey:Self.preferenceKey)}
        return accepted
    }
    @MainActor func clear(){mutate{$0.clear()};UserDefaults.standard.removeObject(forKey:Self.preferenceKey)}
    func observe(_ anchor:WorldAnchor,removed:Bool,at time:Double,session:UInt64){
        mutate{$0.observe(id:anchor.id,matrix:anchor.originFromAnchorTransform,tracked:anchor.isTracked,removed:removed,at:time,session:session)}
    }
    @discardableResult func restoreCurrentSnapshot(_ anchor:WorldAnchor,expectedRevision:UInt64,session:UInt64)->Bool {
        mutate{$0.restoreCurrentSnapshot(id:anchor.id,matrix:anchor.originFromAnchorTransform,tracked:anchor.isTracked,
            expectedRevision:expectedRevision,at:CACurrentMediaTime(),session:session)}
    }
    @discardableResult func installAutomaticMap(_ value:KleptonRoomMeshMap,roomID:UUID,expectedGeneration:UInt64,session:UInt64)->Bool {
        mutate { state in
            guard state.installAutomaticArea(value.nativeArea,roomID:roomID,expectedGeneration:expectedGeneration,session:session) else{return false}
            mesh=value;return true
        }
    }
    @discardableResult func invalidateAutomaticMap(unavailable:Bool,issue:KleptonRoomScanIssue?=nil,
        expectedGeneration:UInt64?=nil,session:UInt64)->Bool {
        mutate {state in
            guard state.invalidateAutomatic(unavailable:unavailable,issue:issue,
                expectedGeneration:expectedGeneration,session:session) else{return false}
            mesh=nil;return true
        }
    }
    private func publish(cancel:Bool){
        #if KL_ALYX_LAUNCHER
        // Invalidate pending native releases immediately on this callback,
        // rather than waiting for another render-frame gesture update.
        if cancel {klvr_point_teleport_invalidate()}
        klvr_optical_tracking_update(state.positionalTrackingReady ? 1:0,state.inputTrackingRevision)
        if let area=state.area {
            var matrix=area.worldFromArea
            withUnsafeBytes(of:&matrix){_=klvr_room_area_update(1,$0.bindMemory(to:Float.self).baseAddress,area.sideLength)}
        } else {_=klvr_room_area_update(state.configured ? 1:0,nil,KleptonRoomArea.side)}
        #endif
    }
}
