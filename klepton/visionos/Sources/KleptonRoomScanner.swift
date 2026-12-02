import ARKit
import Foundation
import Metal
import QuartzCore
import simd

// ARKit owns perception. This actor coalesces its updates and builds an
// immutable physical-space field off the render thread. No room mesh is saved.
actor KleptonRoomScanner {
    enum Purpose:String,Sendable {case game,preview}
    private var purpose:Purpose = .game
    private struct BuildResult:Sendable {
        var map:KleptonRoomMeshMap?
        var reason:String
        var meshes:Int
        var floorFaces:Int
        var obstacleFaces:Int
    }
    private var dirty=true
    private var runID=UUID()
    private var previousRoom:UUID?
    private var positionRefresh=KleptonRoomScanPosition()
    private var lastReport=0.0
    private var lastPhase=""
    private func markDirty(){dirty=true}
    func run(world:WorldTrackingProvider,scene:SceneReconstructionProvider,rooms:RoomTrackingProvider,purpose:Purpose = .game,
             context:@escaping @Sendable ()->UInt64,
             accept:@escaping @Sendable (KleptonRoomMeshMap,UUID,UInt64)->Bool,
             unavailable:@escaping @Sendable (KleptonRoomScanIssue,UInt64?)->Bool,enabled:@escaping @Sendable ()->Bool = {true}) async {
        let id=UUID(),fallbackRoom=UUID();runID=id;dirty=true;previousRoom=nil;positionRefresh = .init();lastReport=0;lastPhase=""
        self.purpose=purpose
        var lastContext:UInt64?
        await withTaskGroup(of:Void.self) { group in
            group.addTask { [weak self] in
                for await _ in scene.anchorUpdates {if Task.isCancelled{return};await self?.markDirty()}
            }
            group.addTask { [weak self] in
                for await _ in rooms.anchorUpdates {if Task.isCancelled{return};await self?.markDirty()}
            }
            while !Task.isCancelled && runID==id && enabled() {
                // Even a one-frame tracking loss/recenter can occur between
                // scanner ticks. The shared generation records that event.
                let capture=KleptonRoomScanCapture(context:context)
                let currentContext=capture.generation
                if currentContext != lastContext {dirty=true;lastContext=currentContext}
                if world.state != .running || scene.state != .running {
                    dirty=true
                    if unavailable(scene.state == .stopped ? .unavailable:.learning,currentContext) {
                        report(.init(reason:"provider_unavailable",meshes:0,floorFaces:0,obstacleFaces:0))
                    }
                } else if let head=world.queryDeviceAnchor(atTimestamp:CACurrentMediaTime()),head.trackingState == .tracked {
                    let raw=head.originFromAnchorTransform
                    let p=SIMD3(raw[3].x,raw[3].y,raw[3].z)
                    let room=rooms.state == .running ? rooms.currentRoomAnchor:nil
                    let roomID=room?.id ?? fallbackRoom
                    if previousRoom != roomID {
                        if unavailable(.learning,currentContext) {previousRoom=roomID}
                        dirty=true
                    }
                    if positionRefresh.needsRefresh(p) {dirty=true}
                    if dirty,let anchors=capture.readGeometry(context:context,{scene.allAnchors}) {
                        dirty=false;positionRefresh.began(at:p)
                        let generation=capture.generation
                        let job=Task.detached(priority:.utility) {Self.build(anchors:anchors,room:room,head:p)}
                        let result=await withTaskCancellationHandler(operation:{await job.value},onCancel:{job.cancel()})
                        guard !Task.isCancelled,runID==id,enabled() else{break}
                        let currentRoomID=(rooms.state == .running ? rooms.currentRoomAnchor?.id:nil) ?? fallbackRoom
                        if world.state != .running || scene.state != .running || currentRoomID != roomID || world.queryDeviceAnchor(atTimestamp:CACurrentMediaTime())?.trackingState != .tracked {
                            _=unavailable(.learning,generation);dirty=true
                        } else if let map=result.map {
                            if !accept(map,roomID,generation) {dirty=true}
                            else {report(result)}
                        } else {
                            // Reject stale failures atomically at the state
                            // owner, as accept() already does for valid maps.
                            if unavailable(.diagnostic(result.reason),generation) {report(result)}
                            else {dirty=true}
                        }
                    }
                } else {
                    dirty=true
                    if unavailable(.learning,currentContext) {report(.init(reason:"head_tracking_unavailable",meshes:0,floorFaces:0,obstacleFaces:0))}
                }
                do {try await Task.sleep(for:.milliseconds(250))} catch {break}
            }
            group.cancelAll()
        }
    }
    private func report(_ result:BuildResult) {
        let now=CACurrentMediaTime()
        guard result.reason != lastPhase || now-lastReport>=1 else{return}
        let changed=result.reason != lastPhase;lastPhase=result.reason;lastReport=now
        if changed {NSLog("[room-scan] phase=%@ meshes=%d floor_faces=%d cells=%d",result.reason,result.meshes,result.floorFaces,result.map?.reachableCells ?? 0)}
        let payload:[String:Any]=["schema":1,"build":Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown",
            "phase":result.reason,"purpose":purpose.rawValue,"run":runID.uuidString,"observedUptime":now,"meshCount":result.meshes,"floorFaces":result.floorFaces,"obstacleFaces":result.obstacleFaces,
            "mappedCells":result.map?.reachableCells ?? 0,"ready":result.map != nil]
        if let url=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask).first?.appendingPathComponent("room-awareness-status.json"),
           let data=try? JSONSerialization.data(withJSONObject:payload,options:.sortedKeys) {try? data.write(to:url,options:.atomic)}
    }
    private static func build(anchors:[MeshAnchor],room:RoomAnchor?,head:SIMD3<Float>)->BuildResult {
        var floors=[KleptonRoomTriangle](),obstacles=[KleptonRoomTriangle]()
        func failure(_ reason:String)->BuildResult {.init(reason:reason,meshes:anchors.count,floorFaces:floors.count,obstacleFaces:obstacles.count)}
        let ids=Set(room?.meshAnchorIDs ?? [])
        for anchor in anchors {
            if Task.isCancelled {return failure("cancelled")}
            if !ids.isEmpty && !ids.contains(anchor.id) {continue}
            let m=anchor.originFromAnchorTransform,g=anchor.geometry,v=g.vertices,f=g.faces
            guard KleptonRoomArea.rigid(m),v.format == .float3,v.componentsPerVector==3,
                  v.count>0,v.count<=1000000,v.offset>=0,v.offset<=v.buffer.length,v.stride>=12,v.stride<=256,
                  v.offset+(v.count-1)*v.stride+12<=v.buffer.length,
                  f.primitive == .triangle,f.count>=0,f.count<=200000,[2,4].contains(f.bytesPerIndex),
                  f.count*3*f.bytesPerIndex<=f.buffer.length else{return failure("geometry_format")}
            let classifications=g.classifications
            if let c=classifications {
                guard c.format == .uchar,c.componentsPerVector==1,c.count>=f.count,c.offset>=0,c.offset<=c.buffer.length,c.stride>=1,c.stride<=64,
                      f.count==0 || c.offset+(f.count-1)*c.stride+1<=c.buffer.length else{return failure("classification_format")}
            }
            func point(_ index:Int)->SIMD3<Float>? {
                guard index>=0,index<v.count else{return nil}
                let base=v.buffer.contents().advanced(by:v.offset+index*v.stride)
                let p=m*SIMD4(base.loadUnaligned(as:Float.self),base.advanced(by:4).loadUnaligned(as:Float.self),base.advanced(by:8).loadUnaligned(as:Float.self),1)
                guard p.x.isFinite,p.y.isFinite,p.z.isFinite,simd_length(SIMD3(p.x,p.y,p.z))<10000 else{return nil};return SIMD3(p.x,p.y,p.z)
            }
            for face in 0..<f.count {
                if face%1024==0 && Task.isCancelled {return failure("cancelled")}
                let start=f.buffer.contents().advanced(by:face*3*f.bytesPerIndex)
                func index(_ n:Int)->Int {
                    let p=start.advanced(by:n*f.bytesPerIndex)
                    return f.bytesPerIndex==2 ? Int(p.loadUnaligned(as:UInt16.self)):Int(p.loadUnaligned(as:UInt32.self))
                }
                guard let a=point(index(0)),let b=point(index(1)),let c=point(index(2)) else{return failure("invalid_geometry")}
                guard let triangle=KleptonRoomTriangle(a,b,c) else{continue}
                let label=classifications.map{Int($0.buffer.contents().advanced(by:$0.offset+face*$0.stride).load(as:UInt8.self))}
                if label == SurfaceClassification.floor.rawValue {floors.append(triangle)}
                else {obstacles.append(triangle)}
                if floors.count+obstacles.count>200000 {return failure("geometry_budget")}
            }
        }
        guard !Task.isCancelled else{return failure("cancelled")}
        let map=KleptonRoomMeshMap(floors:floors,obstacles:obstacles,head:head,insideRoom:room.map { r in {r.contains($0)} })
        return .init(map:map,reason:map != nil ? "ready":floors.isEmpty ? "floor_unseen":"clear_space_unavailable",
                     meshes:anchors.count,floorFaces:floors.count,obstacleFaces:obstacles.count)
    }
}
