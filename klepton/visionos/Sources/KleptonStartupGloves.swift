#if os(visionOS)
import ARKit
import Foundation
import QuartzCore
import RealityKit
import SwiftUI

// A separate visual-only ARKit lifetime for the startup mixed space. It never
// creates a game compositor, publishes controls or records tracking data.
@MainActor final class KleptonStartupGloveSession:ObservableObject {
    static let spaceID="startup-black-gloves"
    enum Status:Equatable {
        case idle,loading,requestingPermission,waitingForHands
        case tracking(left:Bool,right:Bool,jointFit:Bool)
        case unavailable(String)
        var message:String {
            switch self {
            case .idle:return "Gloves are off."
            case .loading:return "Preparing your gloves…"
            case .requestingPermission:return "Allow hand tracking to show your gloves."
            case .waitingForHands:return "Bring your hands into view."
            case .tracking(_,_,let fitted):return fitted
                ? "Glove fit adjusted."
                : "Gloves are following your hands. Adjusting the fit…"
            case .unavailable(let reason):return reason
            }
        }
    }
    @Published private(set) var status:Status = .idle
    let content=Entity()
    private let assetDirectory:URL?
    private var lifetime=KleptonStartupGloveLifetime()
    private var session:ARKitSession?
    private var provider:HandTrackingProvider?
    private var tasks=[Task<Void,Never>]()
    private var gloves=[KleptonStartupGloveHand:KleptonStartupGloveModel]()
    private var lastObservation=[KleptonStartupGloveHand:Double]()
    private var minimumObservationTime = -Double.infinity
    private var recentering=false
    private static let maximumPoseAge=0.1

    // Root can inject the reviewed bundle directory. Missing assets are an
    // honest unavailable state, never a fallback skeletal demo or billboard.
    init(assetDirectory:URL?=nil) {
        self.assetDirectory=assetDirectory ?? Bundle.main.resourceURL?.appendingPathComponent("StartupGloves",isDirectory:true)
    }
    var currentOwner:UUID? {lifetime.current?.owner}
    var preferredUpperLimbVisibility:Visibility {
        // The system preference is scene-wide. A visible single tracked glove
        // should not be obscured merely because the other hand left view.
        if case .tracking(let left,let right,_)=status,left || right {return .hidden}
        return .automatic
    }
    func start(owner:UUID) async {
        guard lifetime.current?.owner != owner else{return}
        retire()
        let token=lifetime.begin(owner:owner)
        defer {if Task.isCancelled,lifetime.accepts(token) {stop(owner:owner)}}
        guard HandTrackingProvider.isSupported else {status = .unavailable("Hand tracking is not available here.");return}
        guard let directory=assetDirectory else {status = .unavailable("Glove models are unavailable in this build.");return}
        status = .loading
        do {
            if gloves.isEmpty {
                let loaded=try await KleptonStartupGloveModel.loadPair(directory:directory)
                guard lifetime.accepts(token),!Task.isCancelled else{return}
                gloves=loaded
                for glove in loaded.values {content.addChild(glove.root)}
            }
        } catch {
            guard lifetime.accepts(token),!Task.isCancelled else{return}
            status = .unavailable("The glove models could not be loaded.");return
        }
        guard lifetime.accepts(token),!Task.isCancelled else{return}
        let ar=ARKitSession(),hands=HandTrackingProvider()
        session=ar;provider=hands;status = .requestingPermission
        let authorization=await ar.requestAuthorization(for:[.handTracking])
        guard lifetime.accepts(token),!Task.isCancelled else{ar.stop();return}
        guard authorization[.handTracking] == .allowed else {
            status = .unavailable("Allow Hand Tracking in Settings to show your gloves.");ar.stop();return
        }
        do {try await ar.run([hands])}
        catch {
            guard lifetime.accepts(token),!Task.isCancelled else{ar.stop();return}
            status = .unavailable("Hand tracking could not start. You can still use the launcher.");ar.stop();return
        }
        guard lifetime.accepts(token),!Task.isCancelled else{ar.stop();return}
        status = .waitingForHands
        tasks.append(Task { [weak self] in
            for await update in hands.anchorUpdates {
                guard let self,!Task.isCancelled,self.lifetime.accepts(token) else{return}
                self.accept(update.anchor,removed:update.event == .removed)
            }
        })
        tasks.append(Task { [weak self] in
            for await event in ar.events {
                guard let self,!Task.isCancelled,self.lifetime.accepts(token) else{return}
                switch event {
                case let .authorizationChanged(type,authorization) where type == .handTracking && authorization != .allowed:
                    self.hideAll();self.status = .unavailable("Hand Tracking permission is unavailable.");ar.stop()
                case let .dataProviderStateChanged(providers,state,error) where providers.contains(where:{$0 === hands}):
                    if state != .running && hands.state != .running {
                        self.hideAll()
                        if error != nil || state == .stopped {self.status = .unavailable("Hand tracking stopped. You can still use the launcher.")}
                        else if case .unavailable=self.status {} else {self.status = .waitingForHands}
                    }
                default:break
                }
            }
        })
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for:.milliseconds(25))
                guard let self,!Task.isCancelled,self.lifetime.accepts(token) else{return}
                let now=CACurrentMediaTime()
                for hand in KleptonStartupGloveHand.allCases {
                    if let observed=self.lastObservation[hand],now-observed>Self.maximumPoseAge || now<observed-0.02 {
                        self.gloves[hand]?.hide();self.lastObservation[hand]=nil
                    }
                }
                self.refreshTrackingStatus()
            }
        })
    }
    func stop(owner:UUID) {
        guard lifetime.stop(owner:owner) else{return}
        retire();status = .idle
    }
    func worldRecenter(began:Bool,owner:UUID) {
        guard lifetime.current?.owner==owner else{return}
        recentering=began;minimumObservationTime=CACurrentMediaTime();hideAll()
        refreshTrackingStatus()
    }
    private func retire() {
        if let owner=lifetime.current?.owner {_=lifetime.stop(owner:owner)}
        tasks.forEach{$0.cancel()};tasks=[]
        session?.stop();session=nil;provider=nil
        recentering=false;minimumObservationTime = -Double.infinity
        hideAll()
        // Release startup GPU/model resources before the game owns the space.
        // Fits are memory-only and must not follow a different wearer/session.
        for glove in gloves.values {glove.resetFit();glove.root.removeFromParent()}
        gloves=[:]
    }
    private func hideAll() {
        gloves.values.forEach{$0.hide()};lastObservation=[:]
    }
    private func accept(_ anchor:HandAnchor,removed:Bool) {
        let hand:KleptonStartupGloveHand
        switch anchor.chirality {case .left:hand = .left;case .right:hand = .right;@unknown default:return}
        let now=CACurrentMediaTime()
        if let previous=lastObservation[hand],anchor.timestamp<previous {return}
        guard !removed,anchor.isTracked,!recentering,provider?.state == .running,
              anchor.timestamp.isFinite,anchor.timestamp>=minimumObservationTime,
              now-anchor.timestamp >= -0.02,now-anchor.timestamp<=Self.maximumPoseAge,
              let skeleton=anchor.handSkeleton,let glove=gloves[hand] else {
            gloves[hand]?.hide();lastObservation[hand]=nil;refreshTrackingStatus();return
        }
        var direct=[Bool]()
        let points=glove.rig.semanticNames.compactMap {name->SIMD3<Float>? in
            guard let joint=Self.joints[name] else{return nil}
            let value=skeleton.joint(joint)
            direct.append(value.isTracked)
            let world=anchor.originFromAnchorTransform*value.anchorFromJointTransform
            return KleptonStartupGloveRig.position(world)
        }
        if glove.apply(points:points,directlyTracked:direct,observedAt:anchor.timestamp,now:now) {lastObservation[hand]=anchor.timestamp}
        else {lastObservation[hand]=nil}
        refreshTrackingStatus()
    }
    private func refreshTrackingStatus() {
        guard provider != nil else{return}
        if case .unavailable=status {return}
        let left=gloves[.left]?.root.isEnabled == true,right=gloves[.right]?.root.isEnabled == true
        let fitted=gloves[.left]?.hasMeasuredJointFit == true && gloves[.right]?.hasMeasuredJointFit == true
        let next:Status=left || right ? .tracking(left:left,right:right,jointFit:fitted):.waitingForHands
        if status != next {status=next}
    }
    private static let joints:[String:HandSkeleton.JointName] = [
        "wrist":.wrist,"thumbKnuckle":.thumbKnuckle,"thumbIntermediateBase":.thumbIntermediateBase,
        "thumbIntermediateTip":.thumbIntermediateTip,"thumbTip":.thumbTip,
        "indexFingerMetacarpal":.indexFingerMetacarpal,"indexFingerKnuckle":.indexFingerKnuckle,
        "indexFingerIntermediateBase":.indexFingerIntermediateBase,"indexFingerIntermediateTip":.indexFingerIntermediateTip,"indexFingerTip":.indexFingerTip,
        "middleFingerMetacarpal":.middleFingerMetacarpal,"middleFingerKnuckle":.middleFingerKnuckle,
        "middleFingerIntermediateBase":.middleFingerIntermediateBase,"middleFingerIntermediateTip":.middleFingerIntermediateTip,"middleFingerTip":.middleFingerTip,
        "ringFingerMetacarpal":.ringFingerMetacarpal,"ringFingerKnuckle":.ringFingerKnuckle,
        "ringFingerIntermediateBase":.ringFingerIntermediateBase,"ringFingerIntermediateTip":.ringFingerIntermediateTip,"ringFingerTip":.ringFingerTip,
        "littleFingerMetacarpal":.littleFingerMetacarpal,"littleFingerKnuckle":.littleFingerKnuckle,
        "littleFingerIntermediateBase":.littleFingerIntermediateBase,"littleFingerIntermediateTip":.littleFingerIntermediateTip,"littleFingerTip":.littleFingerTip
    ]
}

struct KleptonStartupGloveSpace:View {
    @ObservedObject var session:KleptonStartupGloveSession
    @Environment(\.scenePhase) private var scenePhase
    @State private var owner=UUID()
    var sessionAllowed:()->Bool = {true}
    var onDisappear:()->Void = {}
    var onUnavailable:()->Void = {}
    var body:some View {
        RealityView {content in content.add(session.content)}
            .task {if sessionAllowed() {await session.start(owner:owner)}}
            .onDisappear {session.stop(owner:owner);onDisappear()}
            .onChange(of:session.status) {_,status in
                if session.currentOwner==owner,case .unavailable=status {onUnavailable()}
            }
            .onChange(of:scenePhase) {_,phase in
                if phase == .background {session.stop(owner:owner)}
                else if phase == .active {Task {if sessionAllowed() {await session.start(owner:owner)}}}
            }
            .onWorldRecenter {phase in
                switch phase {
                case .began:session.worldRecenter(began:true,owner:owner)
                case .ended:session.worldRecenter(began:false,owner:owner)
                @unknown default:session.worldRecenter(began:true,owner:owner)
                }
            }
    }
}

// Shared only by the native Alyx launcher, its startup scene and room buttons.
// The game compositor keeps its own hand session and rendering unchanged.
@MainActor final class KleptonStartupGloveCoordinator:ObservableObject {
    static let shared=KleptonStartupGloveCoordinator()
    // Keep the established scene identity and transition protocol. Default
    // startup uses the room preview and system hands; no glove model/session.
    static let spaceID="startup-black-gloves"
    @Published private(set) var startupTicket:UInt64?
    @Published private(set) var notice:String?
    @Published private(set) var roomTicket:KleptonStartupGloveDriver.RoomTicket?
    private var openAction:OpenImmersiveSpaceAction?
    private var dismissAction:DismissImmersiveSpaceAction?
    private lazy var driver=KleptonStartupGloveDriver(
        open:{[weak self] _ in
            guard let action=self?.openAction else{return .failed}
            switch await action(id:Self.spaceID) {
            case .opened:return .opened
            case .userCancelled:return .cancelled
            case .error:return .failed
            @unknown default:return .failed
            }
        },stop:{_ in
            // The driver's registered callback owns the exact startup preview
            // provider lifetime; this seam has no global session to stop.
        },dismiss:{[weak self] in
            guard let action=self?.dismissAction else{return false}
            // SwiftUI returns Void, with no failure result. Awaiting its return
            // is the platform completion boundary; the driver also tests an
            // unavailable/interrupted executor without assuming success.
            await action();return true
        },changed:{[weak self] ticket,message in
            self?.startupTicket=ticket
            if let message {self?.notice=message}
        },roomChanged:{[weak self] ticket in self?.roomTicket=ticket})
    func configure(open:OpenImmersiveSpaceAction,dismiss:DismissImmersiveSpaceAction) {
        openAction=open;dismissAction=dismiss
    }
    func startAutomatically() {driver.beginAutomaticStartup()}
    func scenePhaseChanged(_ phase:ScenePhase) {
        // Permission sheets transiently make the app inactive; do not close
        // their owner or resume a stale automatic request in response.
        if phase == .active {driver.setAppActive(true)}
        else if phase == .background {driver.setAppActive(false)}
    }
    func prepare(_ destination:KleptonStartupGloveHandoff.Destination) async -> Bool {
        await driver.prepare(destination)
    }
    func reservePlay() async -> UUID? {await driver.reservePlay()}
    func playIsCurrent(_ token:UUID)->Bool {driver.playIsCurrent(token)}
    func commitPlay(_ token:UUID)->Bool {driver.commitPlay(token)}
    func cancelPlay(_ token:UUID) {driver.cancelPlay(token)}
    func openRoom(_ destination:KleptonStartupGloveHandoff.Destination,
                  action:@MainActor () async -> OpenImmersiveSpaceAction.Result) async -> KleptonStartupGloveDriver.RoomOutcome {
        let outcome=await driver.openRoom(destination) {
            switch await action() {
            case .opened:return .opened
            case .userCancelled:return .cancelled
            case .error:return .failed
            @unknown default:return .failed
            }
        }
        if outcome.result == .opened {notice=nil}
        return outcome
    }
    func roomSessionAllowed(_ ticket:KleptonStartupGloveDriver.RoomTicket)->Bool {driver.roomSessionAllowed(ticket)}
    func registerRoomStop(_ ticket:KleptonStartupGloveDriver.RoomTicket,stop:@escaping @MainActor ()->Void) {
        driver.registerRoomStop(ticket,stop:stop)
    }
    func roomDisappeared(_ ticket:KleptonStartupGloveDriver.RoomTicket) {driver.roomDisappeared(ticket)}
    func closeRoom(_ ticket:KleptonStartupGloveDriver.RoomTicket?) async -> Bool {
        guard let ticket else{return true}
        return await driver.closeRoom(ticket)
    }
    func canProceed(_ destination:KleptonStartupGloveHandoff.Destination)->Bool {driver.canProceed(destination)}
    func sessionAllowed(ticket:UInt64)->Bool {driver.sessionAllowed(ticket:ticket)}
    func spaceDisappeared(ticket:UInt64) {driver.spaceDisappeared(ticket:ticket)}
    func registerStartupStop(ticket:UInt64,stop:@escaping @MainActor ()->Void) {
        driver.registerStartupStop(ticket:ticket,stop:stop)
    }
    func unavailable(ticket:UInt64,reason:String) {
        guard startupTicket==ticket else{return}
        notice=reason
        driver.startupUnavailable(ticket:ticket)
    }
}

struct KleptonStartupGloveStatus:View {
    @ObservedObject private var coordinator=KleptonStartupGloveCoordinator.shared
    @ObservedObject private var preview=KleptonRoomPreview.shared
    var body:some View {
        if let notice=coordinator.notice {
            Text(notice).font(.footnote).foregroundStyle(.secondary)
                .padding(10).background(.thinMaterial,in:RoundedRectangle(cornerRadius:12))
        } else if coordinator.startupTicket != nil {
            Text(preview.message).font(.footnote).foregroundStyle(.secondary)
                .padding(10).background(.thinMaterial,in:RoundedRectangle(cornerRadius:12))
        }
    }
}
#endif
