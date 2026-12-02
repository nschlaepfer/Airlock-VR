import SwiftUI
import RealityKit
import ARKit
import QuartzCore
import simd

@MainActor final class KleptonRoomSetup: ObservableObject {
    static let shared=KleptonRoomSetup()
    static let spaceID="five-foot-room-setup"
    @Published var message="Preview a 5 × 5 ft square in your room before saving it."
    @Published var candidate:KleptonRoomArea?
    @Published var canConfirm=false
    @Published var saved=false
    @Published var active=false
    @Published var placed=false
    @Published var showGrid=true
    @Published var roomConflict=false
    @Published var saving=false
    @Published var operationMessage:String?
    private var draft=KleptonRoomPlacementDraft()
    private var selectedReference:(id:UUID,transform:simd_float4x4)?
    @Published var canPlaceManually=false
    @Published var manualFloor=false
    @Published var manualBusy=false
    @Published var floorAdjustment:Float=0
    private var manualID:UUID?
    private var manualAnchor:WorldAnchor?
    private var manualTimestamp:Double?
    private var manualDeadline=KleptonRoomAnchorDeadline()
    private var saveDeadline=KleptonRoomAnchorDeadline()
    private var mappingAllowed=false
    private var previewFailure:String="none"
    private var lastDiagnostic=""
    private var diagnosticCount=0
    private var session:ARKitSession?
    private var world:WorldTrackingProvider?
    private var planes:PlaneDetectionProvider?
    private var rooms:RoomTrackingProvider?
    private var floors:[UUID:PlaneAnchor]=[:]
    private var floorTimes:[UUID:Double]=[:]
    private var minimumFloorTime=0.0
    private var tasks:[Task<Void,Never>]=[]
    private var stability=KleptonRoomPlacementStability()
    private var transaction=KleptonRoomSaveTransaction()
    private var pendingAnchor:(anchor:WorldAnchor,time:Double)?
    private var previousAnchor:UUID?
    var currentToken:UInt64 {transaction.token}

    func begin()->UInt64 {
        if active {stop(transaction.token)}
        let token=KleptonRoomTracking.shared.beginSession(game:false)
        transaction.begin(token)
        active=true;saved=false;canConfirm=false;candidate=nil
        saving=false;operationMessage=nil;manualDeadline = .init();saveDeadline = .init();previewFailure="none"
        placed=false;showGrid=true;roomConflict=false;draft.reset();selectedReference=nil;lastDiagnostic="";diagnosticCount=0
        manualFloor=false;manualBusy=false;manualID=nil;manualAnchor=nil;manualTimestamp=nil;floorAdjustment=0;canPlaceManually=false
        floors=[:];floorTimes=[:];minimumFloorTime=CACurrentMediaTime()
        stability = .init();pendingAnchor=nil;previousAnchor=nil
        return token
    }

    func start(_ token:UInt64) async {
        guard transaction.isCurrent(token) else{return}
        let session=ARKitSession(),world=WorldTrackingProvider(),planes=PlaneDetectionProvider(alignments:[.horizontal])
        let rooms=RoomTrackingProvider.isSupported ? RoomTrackingProvider():nil
        self.session=session;self.world=world;self.planes=planes;self.rooms=rooms
        let auth=await session.requestAuthorization(for:[.worldSensing])
        guard transaction.isCurrent(token),self.session === session else{return}
        mappingAllowed=auth[.worldSensing] == .allowed
        if !mappingAllowed {self.planes=nil;self.rooms=nil}
        do {
            var providers:[any DataProvider]=[world]
            if mappingAllowed {providers.append(planes);if let rooms {providers.append(rooms)}}
            try await session.run(providers)
        }
        catch {if transaction.isCurrent(token){report("start_failed","Room tracking could not start. Close setup and try again.")};return}
        guard transaction.isCurrent(token),self.session === session else {session.stop();return}
        refreshPreview(token)
        tasks.append(Task { [weak self] in
            for await update in planes.anchorUpdates {
                guard let self,!Task.isCancelled,self.transaction.isCurrent(token) else{return}
                guard world.state == .running,planes.state == .running,update.timestamp>=self.minimumFloorTime,
                      self.floorTimes[update.anchor.id].map({update.timestamp>$0}) ?? true else{continue}
                self.floorTimes[update.anchor.id]=update.timestamp
                if update.event == .removed {self.floors.removeValue(forKey:update.anchor.id)}
                else {
                    let floor:Bool
                    if #available(visionOS 26.0,*) {floor=update.anchor.surfaceClassification == .floor}
                    else {floor=update.anchor.classification == .floor}
                    if floor {self.floors[update.anchor.id]=update.anchor}
                    else {self.floors.removeValue(forKey:update.anchor.id)}
                }
            }
        })
        tasks.append(Task { [weak self] in
            for await update in world.anchorUpdates {
                guard let self,!Task.isCancelled,self.transaction.isCurrent(token) else{return}
                let anchor=update.anchor,removed=update.event == .removed
                if anchor.id == self.manualID {
                    guard self.manualTimestamp.map({update.timestamp>$0}) ?? true else{continue}
                    self.manualTimestamp=update.timestamp
                    self.manualAnchor=anchor.isTracked && !removed ? anchor:nil
                    if removed {
                        self.manualDeadline.cancel(anchor.id,session:token)
                        self.manualID=nil;self.manualBusy=false;self.draft.reset();self.placed=false
                        self.operationMessage="The manual floor marker was lost. Place it again when tracking returns."
                    }
                    self.refreshPreview(token)
                } else if anchor.id == self.transaction.pending {
                    let accepted=self.transaction.observe(anchor.id,tracked:anchor.isTracked,removed:removed,at:update.timestamp,token:token)
                    if accepted {
                        self.pendingAnchor=anchor.isTracked && !removed ? (anchor,update.timestamp):nil
                        if removed {
                            self.saveDeadline.cancel(anchor.id,session:token);self.saving=false
                            self.operationMessage="The area could not be anchored. Check the preview and save again."
                        }
                        await self.finishConfirmation(token)
                    }
                } else if self.saved {
                    KleptonRoomTracking.shared.observe(anchor,removed:removed,at:update.timestamp,session:token)
                    self.candidate=KleptonRoomTracking.shared.snapshot(session:token).area
                }
            }
        })
        tasks.append(Task { [weak self] in
            for await event in session.events {
                guard let self,!Task.isCancelled,self.transaction.isCurrent(token) else{return}
                if case let .dataProviderStateChanged(providers,state,_) = event,
                   providers.contains(where:{$0 === world || $0 === planes}),state != .running {
                    let worldRunning=world.state == .running
                    if planes.state != .running || !worldRunning {
                        self.floors=[:];self.floorTimes=[:];self.minimumFloorTime=CACurrentMediaTime()
                    }
                    if !worldRunning {
                        self.manualAnchor=nil;self.manualTimestamp=CACurrentMediaTime()
                        KleptonRoomTracking.shared.recenter(session:token)
                        self.trackingUnavailable(token,provider:false)
                    } else {self.refreshPreview(token)}
                }
            }
        })
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                guard let self,self.transaction.isCurrent(token) else{return}
                self.refreshPreview(token)
                try? await Task.sleep(for:.milliseconds(33))
            }
        })
    }

    private func discard(_ id:UUID?,using world:WorldTrackingProvider?) {
        guard let id,let world else{return}
        Task {try? await world.removeAnchor(forID:id)}
    }
    private func trackingUnavailable(_ token:UInt64,provider:Bool) {
        guard transaction.isCurrent(token) else{return}
        transaction.availability(false,token:token)
        if let id=transaction.abandon(token) {
            saveDeadline.cancel(id,session:token);discard(id,using:world)
            operationMessage="Saving stopped because tracking was lost. Your previous area is unchanged."
        }
        saving=false;pendingAnchor=nil
        KleptonRoomTracking.shared.availability(provider:provider,head:false,session:token)
        canConfirm=false;canPlaceManually=false;candidate=nil;stability = .init()
        report("tracking_unavailable","Tracking is unavailable. Keep still and look around your room.")
    }
    private func expireRequests(_ token:UInt64,at now:Double) {
        if let id=manualDeadline.expire(session:token,at:now),id==manualID {
            manualID=nil;manualAnchor=nil;manualBusy=false
            draft.reset();placed=false;candidate=nil;selectedReference=nil;canConfirm=false;stability = .init()
            discard(id,using:world)
            operationMessage="The floor marker did not become ready. Choose Place floor manually to retry."
        }
        if let id=saveDeadline.expire(session:token,at:now),id==transaction.pending {
            _=transaction.abandon(token);pendingAnchor=nil;saving=false;canConfirm=false;stability = .init()
            discard(id,using:world)
            operationMessage="Saving took too long. Your previous area is unchanged. Check the preview and save again."
        }
    }
    private func refreshPreview(_ token:UInt64) {
        guard transaction.isCurrent(token) else{return}
        expireRequests(token,at:CACurrentMediaTime())
        let running=world?.state == .running
        guard running,let world,let head=world.queryDeviceAnchor(atTimestamp:CACurrentMediaTime()),
              head.trackingState == .tracked,KleptonRoomArea.rigid(head.originFromAnchorTransform) else {
            trackingUnavailable(token,provider:running);return
        }
        canPlaceManually=true
        transaction.availability(true,token:token)
        KleptonRoomTracking.shared.availability(provider:true,head:true,session:token)
        if transaction.pending != nil {return}
        if saved {
            candidate=KleptonRoomTracking.shared.snapshot(session:token).area
            report(candidate == nil ? "finding_saved":"saved",candidate == nil
                ? "Looking for the saved area. Keep still and look around."
                : "Area saved. The outline will appear near its edges during play.")
            return
        }
        if manualFloor {
            previewFailure="none"
            if !manualBusy,let anchor=manualAnchor,anchor.isTracked {
                manualDeadline.cancel(anchor.id,session:token)
                var floor=anchor.originFromAnchorTransform
                floor[3].y+=floorAdjustment
                selectedReference=(anchor.id,floor)
                candidate=draft.locked ? draft.area(on:anchor.id,worldFromFloor:floor)
                    : KleptonRoomArea.floorPreview(head:head.originFromAnchorTransform,floor:floor)
            } else {candidate=nil;selectedReference=nil}
        } else if draft.locked {
            previewFailure="none"
            if let id=draft.floorID,let floor=floors[id] {
                selectedReference=(id,floor.originFromAnchorTransform)
                candidate=draft.area(on:id,worldFromFloor:floor.originFromAnchorTransform)
            } else {candidate=nil;selectedReference=nil}
        } else {
            var failures=Set<String>()
            let options=floors.values.compactMap {plane -> (UUID,simd_float4x4,KleptonRoomArea)? in
                let e=plane.geometry.extent
                switch KleptonRoomArea.detectedFloorPreview(head:head.originFromAnchorTransform,
                    worldFromExtent:plane.originFromAnchorTransform*e.anchorFromExtentTransform) {
                case .success(let area):return (plane.id,plane.originFromAnchorTransform,area)
                case .failure(let reason):failures.insert(reason.rawValue);return nil
                }
            }
            let chosen=options.max{$0.2.worldFromArea[3].y<$1.2.worldFromArea[3].y}
            selectedReference=chosen.map{($0.0,$0.1)};candidate=chosen?.2
            previewFailure=chosen==nil ? failures.sorted().joined(separator:","):"none"
        }
        let currentRoom=rooms?.state == .running ? rooms?.currentRoomAnchor:nil
        roomConflict=candidate.map {area in currentRoom.map{!area.fitsRoom($0.contains)} ?? false} ?? false
        canConfirm=placed && stability.update(candidate,at:CACurrentMediaTime())
        if candidate==nil && manualFloor && manualID==nil {
            report("manual_failed","The manual marker could not be placed. Keep the headset tracking and choose Place floor manually again.")
        } else if candidate==nil && manualFloor {
            report("manual_wait","Waiting for the manual floor marker to track. Look forward; if it does not appear, try Place floor manually again.")
        } else if candidate==nil {
            report(placed ? "floor_lost":floors.isEmpty ? "finding_floor":"floor_unusable",
                placed ? "The floor position changed. Choose Reposition, then place the square again."
                    : floors.isEmpty ? (mappingAllowed ? "Look down and around to find the floor, or choose Place floor manually to show an adjustable preview."
                        : "Automatic floor detection is not allowed. You can choose Place floor manually instead.")
                    : "A floor was detected, but its position is not usable yet. Look around, or choose Place floor manually and align the grid yourself.")
        } else if !placed {
            report("positioning",manualFloor
                ? "Adjust the grid until its bottom rests on the real floor. Face the front and choose Place square here, then inspect every edge."
                : "Stand at the centre, face the front, then choose Place square here. After placing, you can look around freely.")
        } else if !canConfirm {
            report("settling","Square placed. Waiting briefly for its floor position to settle…")
        } else {
            report(roomConflict ? "review_room":"review_clearance",roomConflict
                ? "The detected room outline may cross the square. Check every edge in passthrough and reposition if needed before confirming."
                : "Look around the fixed square. Confirm that the whole area is clear, then save it.")
        }
    }

    private func report(_ code:String,_ text:String) {
        message=text
        let key="\(code):\(canConfirm):\(roomConflict):\(saving):\(operationMessage != nil):\(previewFailure)"
        guard key != lastDiagnostic,diagnosticCount<64 else{return}
        lastDiagnostic=key;diagnosticCount+=1
        NSLog("[room] phase=%@ floors=%d placed=%d preview=%d confirm=%d",code,floors.count,placed ? 1:0,candidate == nil ? 0:1,canConfirm ? 1:0)
        // One bounded diagnostic snapshot; no room coordinates, IDs or imagery.
        let data:[String:Any]=["phase":code,"floorCount":floors.count,"placed":placed,"previewAvailable":candidate != nil,"canConfirm":canConfirm,"roomGeometryWarning":roomConflict,"manualFloor":manualFloor,"mappingAllowed":mappingAllowed,"saving":saving,"operationNeedsRetry":operationMessage != nil,"previewFailure":previewFailure]
        if let url=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask).first?.appendingPathComponent("room-setup-status.json"),
           let bytes=try? JSONSerialization.data(withJSONObject:data,options:[.sortedKeys]) {try? bytes.write(to:url,options:.atomic)}
    }

    func placeHere() {
        refreshPreview(transaction.token)
        guard !saved,transaction.pending==nil,let candidate,let reference=selectedReference,
              draft.place(candidate,on:reference.id,worldFromFloor:reference.transform) else{return}
        operationMessage=nil;placed=true;canConfirm=false;stability = .init();refreshPreview(transaction.token)
    }
    func reposition() {
        guard !saved,transaction.pending==nil else{return}
        operationMessage=nil;draft.reset();placed=false;selectedReference=nil;canConfirm=false;stability = .init();refreshPreview(transaction.token)
    }

    func placeFloorManually() async {
        let token=transaction.token
        guard transaction.isCurrent(token),!saved,!manualBusy,transaction.pending==nil,let world,
              let head=world.queryDeviceAnchor(atTimestamp:CACurrentMediaTime()),head.trackingState == .tracked else{return}
        let old=manualID
        var floor=matrix_identity_float4x4
        let p=head.originFromAnchorTransform[3]
        // This is explicitly an adjustable draft, never a detected floor claim.
        floor[3]=SIMD4(p.x,p.y-1.5,p.z,1)
        let anchor=WorldAnchor(originFromAnchorTransform:floor)
        manualDeadline.arm(anchor.id,session:token,at:CACurrentMediaTime());operationMessage=nil
        manualFloor=true;manualBusy=true;manualID=anchor.id;manualAnchor=nil;manualTimestamp=nil
        floorAdjustment=0;draft.reset();placed=false;candidate=nil;canConfirm=false;stability = .init()
        discard(old,using:world)
        do {
            try await world.addAnchor(anchor)
            guard transaction.isCurrent(token),manualID==anchor.id else {try? await world.removeAnchor(forID:anchor.id);return}
            manualBusy=false;refreshPreview(token)
        } catch {
            discard(anchor.id,using:world)
            guard transaction.isCurrent(token),manualID==anchor.id else{return}
            manualDeadline.cancel(anchor.id,session:token)
            manualID=nil;manualAnchor=nil;manualBusy=false
            operationMessage="The manual marker could not be placed. Keep the headset tracking and try again."
            report("manual_failed","The manual marker could not be placed. Keep the headset tracking and try again.")
        }
    }

    func confirm() async {
        let token=transaction.token
        refreshPreview(token)
        guard canConfirm,let candidate,let world,transaction.pending == nil else{return}
        previousAnchor=KleptonRoomTracking.shared.anchorID()
        let anchor=WorldAnchor(originFromAnchorTransform:candidate.worldFromArea)
        guard transaction.request(anchor.id,token:token) else{return}
        saveDeadline.arm(anchor.id,session:token,at:CACurrentMediaTime())
        saving=true;operationMessage=nil;canConfirm=false;pendingAnchor=nil
        report("saving","Saving the area…")
        do {
            try await world.addAnchor(anchor)
            guard transaction.isCurrent(token),transaction.pending==anchor.id else {
                try? await world.removeAnchor(forID:anchor.id);return
            }
            transaction.acknowledge(anchor.id,token:token)
            await finishConfirmation(token)
        } catch {
            if transaction.isCurrent(token),transaction.pending==anchor.id {
                _=transaction.abandon(token);saveDeadline.cancel(anchor.id,session:token)
                discard(anchor.id,using:world);pendingAnchor=nil;saving=false
                operationMessage="The area could not be saved. Your previous area is unchanged. Check the preview and try again."
            }
        }
    }

    func cancelSave() {
        let token=transaction.token
        guard let id=transaction.abandon(token) else{return}
        saveDeadline.cancel(id,session:token);discard(id,using:world)
        pendingAnchor=nil;saving=false;canConfirm=false;stability = .init()
        operationMessage="Saving cancelled. Your previous area is unchanged."
        refreshPreview(token)
    }

    private func finishConfirmation(_ token:UInt64) async {
        guard transaction.isCurrent(token) else{return}
        refreshPreview(token) // Recheck current provider/head state after awaits.
        guard let pending=pendingAnchor,let area=KleptonRoomArea(worldFromArea:pending.anchor.originFromAnchorTransform),
              transaction.takeCommit(token)==pending.anchor.id else{return}
        saveDeadline.cancel(pending.anchor.id,session:token);saving=false
        guard KleptonRoomTracking.shared.save(pending.anchor,at:pending.time,session:token) else {
            discard(pending.anchor.id,using:world);pendingAnchor=nil
            operationMessage="Tracking changed. Your previous area is unchanged. Check the preview again.";return
        }
        pendingAnchor=nil;saved=true;canConfirm=false;candidate=area
        message="Area saved. The outline will appear near its edges during play."
        let old=previousAnchor,provider=world
        if let old,old != pending.anchor.id {try? await provider?.removeAnchor(forID:old)}
    }

    func stop(_ token:UInt64) {
        guard transaction.isCurrent(token) else{return}
        let abandoned=transaction.stop(token),provider=world,temporaryFloor=manualID
        active=false;tasks.forEach{$0.cancel()};tasks=[];session?.stop();session=nil;world=nil;planes=nil;rooms=nil
        candidate=nil;canConfirm=false;pendingAnchor=nil;floors=[:];floorTimes=[:];saving=false
        manualDeadline = .init();saveDeadline = .init()
        draft.reset();placed=false;selectedReference=nil;roomConflict=false
        manualID=nil;manualAnchor=nil;manualFloor=false;manualBusy=false;canPlaceManually=false
        KleptonRoomTracking.shared.endSession(token)
        discard(abandoned,using:provider);discard(temporaryFloor,using:provider)
    }
}

struct KleptonRoomSetupSheet:View {
    var onPlayWithoutRoom:(()->Void)?=nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openImmersiveSpace) private var openSpace
    @Environment(\.dismissImmersiveSpace) private var closeSpace
    @ObservedObject private var setup=KleptonRoomSetup.shared
    @State private var clearArea=false
    #if KL_ALYX_LAUNCHER && !KL_NO_HANDS
    @State private var ownedRoomTicket:KleptonStartupGloveDriver.RoomTicket?
    #endif
    @State private var opening=false
    @State private var closing=false
    var body:some View {
        ScrollView {
        VStack(alignment:.leading,spacing:16) {
            Text("Your 5 × 5 ft space").font(.largeTitle)
            Text("Preview the square, place it, then check its edges. The grid switch controls the preview; the clearance checkbox confirms your space is clear.")
            Text(setup.message).foregroundStyle(.secondary)
            if let issue=setup.operationMessage {Text(issue).foregroundStyle(.orange)}
            if !setup.active {
                Button("Preview my area") {
                    opening=true
                    Task {
                        #if KL_ALYX_LAUNCHER && !KL_NO_HANDS
                        let opened=await KleptonStartupGloveCoordinator.shared.openRoom(.roomSetup) {
                            await openSpace(id:KleptonRoomSetup.spaceID)
                        }
                        ownedRoomTicket=opened.ticket
                        let result=opened.result
                        #else
                        let result=await openSpace(id:KleptonRoomSetup.spaceID)
                        #endif
                        if case .opened = result {} else {setup.message="Setup did not open. You can try again."}
                        opening=false
                    }
                }.disabled(opening || closing)
            } else {
                Toggle("Show boundary grid",isOn:$setup.showGrid)
                if !setup.saved {
                    Button("Place floor manually") {Task {await setup.placeFloorManually()}}
                        .disabled(!setup.canPlaceManually || setup.manualBusy || setup.saving)
                    if setup.manualFloor {
                        HStack {
                            Text("Lower")
                            Slider(value:$setup.floorAdjustment,in:-0.8...0.8,step:0.02).accessibilityLabel("Manual floor level")
                            Text("Higher")
                        }.disabled(setup.placed || setup.manualBusy || setup.saving)
                        Text("This is a manual estimate. Adjust the bottom of the grid to your real floor before saving.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    if !setup.placed {
                        Button("Place square here") {setup.placeHere()}.disabled(setup.candidate==nil || setup.saving)
                    } else {
                        Button("Reposition square") {clearArea=false;setup.reposition()}.disabled(setup.saving)
                        Toggle("The grid rests on the floor and the whole square is clear",isOn:$clearArea)
                            .disabled(setup.candidate==nil || setup.saving)
                        Button("Save this area") {Task {await setup.confirm()}}
                            .disabled(!clearArea || !setup.canConfirm)
                        if setup.saving {Button("Cancel saving") {setup.cancelSave()}}
                    }
                }
            }
            Text("During play, a grid appears as your head or hands approach the edge. Moving your head too close reveals your room. Check the whole square yourself; people and objects can move into it.")
                .font(.callout).foregroundStyle(.secondary)
            if let onPlayWithoutRoom {
                Button("Play without custom boundary") {
                    guard !closing else{return};closing=true
                    Task {
                        guard await closeOwnedRoom() else{closing=false;return}
                        dismiss();onPlayWithoutRoom()
                    }
                }.disabled(opening || closing)
                Text("Turns off the custom grid and point-to-teleport for this session. Your saved area is kept; visionOS immersion protections remain.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                if !setup.active && KleptonRoomTracking.shared.anchorID() != nil {
                    Button("Forget saved area") {KleptonRoomTracking.shared.clear();setup.message="Saved area removed."}
                }
                Spacer()
                Button("Done") {
                    guard !closing else{return};closing=true
                    Task {if await closeOwnedRoom() {dismiss()} else{closing=false}}
                }.disabled(opening || closing)
            }
        }.padding(28)
        }.frame(width:620,height:680)
        .onChange(of:setup.canConfirm) {_,ready in if !ready {clearArea=false}}
        .interactiveDismissDisabled(setup.active || opening || closing)
    }
    private func closeOwnedRoom() async -> Bool {
        #if KL_ALYX_LAUNCHER && !KL_NO_HANDS
        let closed=await KleptonStartupGloveCoordinator.shared.closeRoom(ownedRoomTicket)
        if !closed {setup.message="The room preview could not close. Try again."}
        return closed
        #else
        if setup.active {setup.stop(setup.currentToken);await closeSpace()}
        return true
        #endif
    }
}

struct KleptonRoomSetupSpace:View {
    var sessionAllowed:()->Bool = {true}
    var onSessionStarted:(@escaping @MainActor ()->Void)->Void = {_ in}
    var onSpaceDisappear:()->Void = {}
    @ObservedObject private var setup=KleptonRoomSetup.shared
    @State private var outline=Entity()
    @State private var grid=Entity()
    @State private var sessionToken:UInt64?
    var body:some View {
        RealityView { content in
            let h=KleptonRoomArea.side/2
            for side in 0..<4 {
                let horizontal=side%2==0
                let mesh=MeshResource.generateBox(size:SIMD3(horizontal ? KleptonRoomArea.side:0.025,0.008,horizontal ? 0.025:KleptonRoomArea.side))
                let line=ModelEntity(mesh:mesh,materials:[UnlitMaterial(color:.cyan)])
                line.position=horizontal ? SIMD3(0,0.012,side==0 ? -h:h):SIMD3(side==1 ? h:-h,0.012,0)
                outline.addChild(line)
            }
            for sign:Float in [-1,1] {
                for i in 0...6 {
                    let u = -h+Float(i)*KleptonRoomArea.side/6
                    for position in [SIMD3<Float>(u,0.9,sign*h),SIMD3<Float>(sign*h,0.9,u)] {
                        let line=ModelEntity(mesh:.generateBox(size:SIMD3(0.012,1.8,0.012)),materials:[UnlitMaterial(color:.cyan)])
                        line.position=position;grid.addChild(line)
                    }
                }
                for i in 1...6 {
                    let y=Float(i)*0.3
                    let xline=ModelEntity(mesh:.generateBox(size:SIMD3(KleptonRoomArea.side,0.012,0.012)),materials:[UnlitMaterial(color:.cyan)])
                    xline.position=SIMD3(0,y,sign*h);grid.addChild(xline)
                    let zline=ModelEntity(mesh:.generateBox(size:SIMD3(0.012,0.012,KleptonRoomArea.side)),materials:[UnlitMaterial(color:.cyan)])
                    zline.position=SIMD3(sign*h,y,0);grid.addChild(zline)
                }
            }
            content.add(outline);content.add(grid)
        } update: { _ in
            outline.isEnabled=setup.candidate != nil
            grid.isEnabled=setup.candidate != nil && setup.showGrid
            if let area=setup.candidate {outline.transform=Transform(matrix:area.worldFromArea);grid.transform=outline.transform}
        }
        .task {
            guard sessionAllowed() else{return}
            let token=setup.begin();sessionToken=token
            onSessionStarted {setup.stop(token)}
            await setup.start(token)
        }
        .onDisappear {if let token=sessionToken {setup.stop(token)};onSpaceDisappear()}
    }
}
