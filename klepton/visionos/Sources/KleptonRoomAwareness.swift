import SwiftUI
import RealityKit
import ARKit
import QuartzCore
import UIKit

@MainActor final class KleptonRoomPreview:ObservableObject {
    static let shared=KleptonRoomPreview()
    static let spaceID="automatic-room-preview"
    @Published var active=false
    @Published var message="Your surroundings appear automatically when the app opens."
    @Published private(set) var failure:String?
    @Published var mesh:MeshResource?
    private var session:ARKitSession?
    private var task:Task<Void,Never>?
    private var scanEpoch:KleptonRoomPreviewEpoch?
    private var token=UUID()
    private var owner:UUID?
    private var presentedAt=0.0
    func start(owner:UUID,admitted:@escaping @MainActor ()->Bool = {true}) async {
        // The async call itself can be delayed after the view registered stop.
        // Recheck the original ticket BEFORE touching the shared preview owner.
        guard admitted(),!Task.isCancelled else{return}
        stop();let id=UUID();token=id;active=true;failure=nil
        message="Preparing your surroundings…"
        self.owner=owner
        guard WorldTrackingProvider.isSupported,SceneReconstructionProvider.isSupported,RoomTrackingProvider.isSupported else {
            fail("Room awareness is unavailable here. You can still use the launcher and Play.",token:id)
            return
        }
        let epoch=KleptonRoomPreviewEpoch();scanEpoch=epoch
        let session=ARKitSession(),world=WorldTrackingProvider(),scene=SceneReconstructionProvider(modes:[.classification]),rooms=RoomTrackingProvider()
        self.session=session
        message="Allow World Sensing to show your surroundings."
        let auth=await session.requestAuthorization(for:[.worldSensing])
        guard token==id,active,admitted(),!Task.isCancelled else {
            session.stop()
            if token==id {stop(owner:owner)}
            return
        }
        guard auth[.worldSensing] == .allowed else{
            fail("Allow World Sensing in Settings to show your surroundings. You can still press Play.",token:id)
            return
        }
        do {try await session.run([world,scene,rooms])}
        catch {
            if admitted(),!Task.isCancelled {fail("Room awareness could not start. You can still use the launcher and Play.",token:id)}
            else if token==id {stop(owner:owner)}
            return
        }
        guard token==id,active,admitted(),!Task.isCancelled else {
            session.stop()
            if token==id {stop(owner:owner)}
            return
        }
        message="Learning your surroundings. Your hands stay visible."
        let scanner=KleptonRoomScanner()
        task=Task { [weak self] in
            await scanner.run(world:world,scene:scene,rooms:rooms,purpose:.preview,context:{epoch.current},accept:{[weak self] map,_,generation in
                guard epoch.accepts(generation) else{return false}
                let time=CACurrentMediaTime()
                Task { @MainActor in self?.present(map,at:time,token:id,generation:generation,epoch:epoch) };return true
            },unavailable:{[weak self] issue,generation in
                let expected=generation ?? epoch.current
                guard epoch.accepts(expected) else{return false}
                let time=CACurrentMediaTime()
                Task { @MainActor in
                    guard let self,self.token==id,self.active,epoch.accepts(expected),time>=self.presentedAt else{return}
                    self.presentedAt=time
                    self.mesh=nil
                    let cue:KleptonMovementCue
                    switch issue {
                    case .learning:cue = .findRoom
                    case .floorUnseen:cue = .roomFloorMissing
                    case .clearSpaceUnavailable:cue = .roomSpaceMissing
                    case .unavailable:cue = .boundaryUnavailable
                    }
                    self.message=cue.title+". "+cue.detail
                }
                return true
            })
        }
    }
    func isOwner(_ owner:UUID)->Bool {active && self.owner==owner}
    private func fail(_ reason:String,token id:UUID) {
        guard token==id,active else{return}
        mesh=nil;message=reason;failure=reason
    }
    private func present(_ map:KleptonRoomMeshMap,at time:Double,token id:UUID,generation:UInt64,epoch:KleptonRoomPreviewEpoch) {
        guard active,token==id,epoch.accepts(generation),time>=presentedAt else{return};presentedAt=time
        var vertices=[SIMD3<Float>](),indices=[UInt32]()
        let d:Float=0.007
        for p in map.previewPoints {
            let base=UInt32(vertices.count)
            vertices += [p+SIMD3(d,0,0),p+SIMD3(-d,0,0),p+SIMD3(0,d,0),p+SIMD3(0,-d,0),p+SIMD3(0,0,d),p+SIMD3(0,0,-d)]
            indices += [0,2,4,2,1,4,1,3,4,3,0,4,2,0,5,1,2,5,3,1,5,0,3,5].map{base+UInt32($0)}
        }
        guard !vertices.isEmpty else{return}
        var descriptor=MeshDescriptor(name:"Mapped room points")
        descriptor.positions=MeshBuffers.Positions(vertices);descriptor.primitives = .triangles(indices)
        if let resource=try? MeshResource.generate(from:[descriptor]) {
            mesh=resource;message="Mapped surfaces appear as soft dots. There is nothing to draw or save."
        }
    }
    func worldRecenter(began:Bool,owner:UUID) {
        guard active,self.owner==owner,let scanEpoch else{return}
        scanEpoch.recenter(began:began);mesh=nil;presentedAt=CACurrentMediaTime()
        message=began ? "Recentering…":"Updating your room. Look around naturally."
    }
    func stop(owner:UUID?=nil) {
        guard owner==nil || self.owner==owner else{return}
        self.owner=nil
        scanEpoch?.stop();scanEpoch=nil
        token=UUID();active=false;task?.cancel();task=nil;session?.stop();session=nil;mesh=nil;presentedAt=0
    }
}

struct KleptonRoomAwarenessSheet:View {
    @ObservedObject private var preview=KleptonRoomPreview.shared
    @Environment(\.openImmersiveSpace) private var openSpace
    @Environment(\.dismissImmersiveSpace) private var closeSpace
    @Environment(\.dismiss) private var dismiss
    #if KL_ALYX_LAUNCHER && !KL_NO_HANDS
    @State private var ownedRoomTicket:KleptonStartupGloveDriver.RoomTicket?
    #endif
    @State private var opening=false
    @State private var closing=false
    var body:some View {
        VStack(alignment:.leading,spacing:20) {
            Text("Room awareness").font(.largeTitle)
            Text("Your surroundings appear as soft dots when the app opens, with your real hands visible. During play, nearby surfaces get soft cues and getting too close reveals your room.")
            Text(preview.message).foregroundStyle(.secondary)
            if !preview.active {
                Button("Preview surroundings") {
                    opening=true
                    Task {
                        #if KL_ALYX_LAUNCHER && !KL_NO_HANDS
                        let opened=await KleptonStartupGloveCoordinator.shared.openRoom(.roomPreview) {
                            await openSpace(id:KleptonRoomPreview.spaceID)
                        }
                        ownedRoomTicket=opened.ticket
                        let result=opened.result
                        #else
                        let result=await openSpace(id:KleptonRoomPreview.spaceID)
                        #endif
                        if case .opened=result {} else{preview.message="The preview did not open. You can try again."}
                        opening=false
                    }
                }.disabled(opening || closing)
            }
            Text("No boundary drawing or saving is needed. Your real hands stay visible while you look around.").font(.callout).foregroundStyle(.secondary)
            Spacer()
            HStack {Spacer();Button("Done") {
                closing=true
                Task {if await closeOwnedRoom() {dismiss()} else{closing=false}}
            }.disabled(opening || closing)}
        }.padding(28).frame(width:600,height:430)
        .interactiveDismissDisabled(preview.active || opening || closing)
    }
    private func closeOwnedRoom() async -> Bool {
        #if KL_ALYX_LAUNCHER && !KL_NO_HANDS
        let closed=await KleptonStartupGloveCoordinator.shared.closeRoom(ownedRoomTicket)
        if !closed {preview.message="The room preview could not close. Try again."}
        return closed
        #else
        if preview.active {preview.stop();await closeSpace()}
        return true
        #endif
    }
}

// Stable reference shared by a view's queued tasks. Aggregate app activity can
// remain active while this immersive scene backgrounds; captured View values
// or the old Environment phase cannot authorize a delayed restart.
@MainActor final class KleptonRoomPreviewViewAdmission {
    private var generation=UUID()
    private var active=true,retired=false
    var permit:UUID? {active && !retired ? generation:nil}
    func accepts(_ permit:UUID)->Bool {active && !retired && generation==permit}
    func setActive(_ value:Bool) {
        guard !retired,active != value else{return}
        active=value;generation=UUID()
    }
    func retire() {retired=true;active=false;generation=UUID()}
}

struct KleptonRoomAwarenessSpace:View {
    var sessionAllowed:@MainActor ()->Bool = {true}
    var onSessionStarted:(@escaping @MainActor ()->Void)->Void = {_ in}
    var onSpaceDisappear:()->Void = {}
    var onUnavailable:(String)->Void = {_ in}
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var preview=KleptonRoomPreview.shared
    @State private var surface=ModelEntity()
    @State private var previewOwner=UUID()
    @State private var viewAdmission=KleptonRoomPreviewViewAdmission()
    var body:some View {
        RealityView {content in content.add(surface)} update:{_ in
            if preview.isOwner(previewOwner),let mesh=preview.mesh {
                var material=UnlitMaterial(color:.cyan)
                material.blending = .transparent(opacity:.init(floatLiteral:0.18))
                surface.model = .init(mesh:mesh,materials:[material]);surface.isEnabled=true
            } else {surface.isEnabled=false}
        }.task {
            if scenePhase == .background {viewAdmission.setActive(false)}
            if let permit=viewAdmission.permit {await startIfAllowed(permit)}
        }
        .onDisappear {viewAdmission.retire();preview.stop(owner:previewOwner);onSpaceDisappear()}
        .onChange(of:preview.failure) {_,failure in
            if viewAdmission.permit != nil,preview.isOwner(previewOwner),let failure,failure==preview.failure {onUnavailable(failure)}
        }
        .onChange(of:scenePhase) {_,phase in
            // Inactive includes permission sheets; background retires only this
            // view's provider owner. A later startup ticket gets a fresh run.
            if phase == .background {
                viewAdmission.setActive(false);preview.stop(owner:previewOwner)
            } else if phase == .active {
                viewAdmission.setActive(true)
                if let permit=viewAdmission.permit {Task {await startIfAllowed(permit)}}
            }
        }
        .onWorldRecenter { phase in
            switch phase {
            case .began:preview.worldRecenter(began:true,owner:previewOwner)
            case .ended:preview.worldRecenter(began:false,owner:previewOwner)
            @unknown default:preview.worldRecenter(began:true,owner:previewOwner)
            }
        }
    }
    private func startIfAllowed(_ permit:UUID) async {
        guard viewAdmission.accepts(permit),sessionAllowed(),!Task.isCancelled,!preview.isOwner(previewOwner) else{return}
        onSessionStarted {preview.stop(owner:previewOwner)}
        await preview.start(owner:previewOwner,admitted:{viewAdmission.accepts(permit) && sessionAllowed()})
        // Cover a rejected start even when its text matches a previous error.
        if viewAdmission.accepts(permit),preview.isOwner(previewOwner),let failure=preview.failure {onUnavailable(failure)}
    }

}
