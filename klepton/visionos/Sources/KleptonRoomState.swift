import Foundation
import simd

enum KleptonRoomScanIssue:Sendable {
    case learning,floorUnseen,clearSpaceUnavailable,unavailable
    static func diagnostic(_ reason:String)->Self {
        switch reason {
        case "floor_unseen":return .floorUnseen
        case "clear_space_unavailable":return .clearSpaceUnavailable
        case "ready","cancelled":return .learning
        default:return .unavailable
        }
    }
    var availability:KleptonRoomState.Availability {
        switch self {
        case .learning:return .anchorUnavailable
        case .floorUnseen:return .floorUnseen
        case .clearSpaceUnavailable:return .clearSpaceUnavailable
        case .unavailable:return .scanUnavailable
        }
    }
}

// Portable lifecycle core. An ARKit callback must carry its provider session
// and observation time; a queued callback cannot revive a different session.
struct KleptonRoomState {
    enum Availability {case notConfigured,starting,positionUnavailable,anchorUnavailable,rendererUnavailable,scanUnavailable,floorUnseen,clearSpaceUnavailable,available}
    private(set) var anchorID:UUID?
    private(set) var session:UInt64=0
    private(set) var generation:UInt64=0
    private(set) var revision:UInt64=0
    private(set) var inputTrackingRevision:UInt64=0
    private var active=false,game=false,provider=false,head=false,renderer=false
    private var useRoom=true
    private(set) var automatic=false
    private var scanIssue:KleptonRoomScanIssue = .learning
    private var automaticRoomID:UUID?
    var configured:Bool {(automatic || anchorID != nil) && (!game || useRoom)}
    // Hand input needs a current positional frame even when room warnings are
    // disabled or no saved area exists. Area readiness is a separate concern.
    // renderer describes optional room-warning graphics, not head sensing.
    // Configured room input still requires those graphics through area/state.
    var positionalTrackingReady:Bool {active && provider && head && !worldRecentering}
    static func trackedHeadPosition(provider:Bool,tracked:Bool,matrix:simd_float4x4?)->SIMD3<Float>? {
        guard provider,tracked,let matrix,KleptonRoomArea.rigid(matrix) else{return nil}
        let p=matrix[3];return SIMD3(p.x,p.y,p.z)
    }
    private var anchorArea:KleptonRoomArea?
    private var epochArea:KleptonRoomArea?
    private var minimumAnchorTime = -Double.infinity
    private(set) var worldRecentering=false
    private(set) var worldOriginRevision:UInt64=0
    private(set) var minimumWorldObservationTime = -Double.infinity
    private var lastAnchorTime:Double?
    var area:KleptonRoomArea? {active && !worldRecentering && configured && provider && head && (!game || renderer) ? anchorArea:nil}
    var availability:Availability {
        if !configured {return .notConfigured}
        if !active || !provider {return .starting}
        if worldRecentering || !head {return .positionUnavailable}
        if game && !renderer {return .rendererUnavailable}
        if automatic && anchorArea==nil {return scanIssue.availability}
        return anchorArea == nil ? .anchorUnavailable:.available
    }

    init(anchorID:UUID?=nil){self.anchorID=anchorID}
    func isCurrent(_ token:UInt64)->Bool {active && token==session}
    func observationDisposition(session token:UInt64?,generation expected:UInt64,
                                worldOriginRevision origin:UInt64)->KleptonRoomObservationDisposition {
        guard let token,isCurrent(token) else{return .retired}
        return generation==expected && worldOriginRevision==origin ? .current:.superseded
    }
    private mutating func changed(context:Bool=true,tracking:Bool=false){
        revision &+= 1;if context {generation &+= 1};if tracking {inputTrackingRevision &+= 1}
    }

    mutating func begin(game:Bool,renderer:Bool,at time:Double,useRoom:Bool=true,automatic:Bool=false)->UInt64 {
        self.useRoom=useRoom
        self.automatic=game && automatic;scanIssue = .learning;automaticRoomID=nil
        session &+= 1;active=true;self.game=game;self.renderer=renderer;provider=false;head=false
        worldRecentering=false;worldOriginRevision &+= 1;minimumWorldObservationTime=time.isFinite ? time:Double.infinity
        anchorArea=nil;epochArea=nil;lastAnchorTime=nil;minimumAnchorTime=time.isFinite ? time:Double.infinity
        changed(tracking:true);return session
    }
    mutating func disableRoomForGame() {
        guard active,game,useRoom else{return}
        useRoom=false;anchorArea=nil;epochArea=nil;changed()
    }
    mutating func end(_ token:UInt64) {
        guard isCurrent(token) else{return}
        active=false;provider=false;head=false;anchorArea=nil;epochArea=nil;changed(tracking:true)
    }
    mutating func configure(_ id:UUID?,session token:UInt64)->Bool {
        guard isCurrent(token) else{return false}
        anchorID=id;anchorArea=nil;epochArea=nil;lastAnchorTime=nil;changed();return true
    }
    mutating func clear() {
        anchorID=nil;anchorArea=nil;epochArea=nil;lastAnchorTime=nil;changed()
    }
    mutating func availability(provider running:Bool,head tracked:Bool,session token:UInt64,at time:Double) {
        guard isCurrent(token),time.isFinite else{return}
        let headNow=running && tracked && !worldRecentering && time>=minimumWorldObservationTime
        guard provider != running || head != headNow else{return}
        if provider && !running {
            anchorArea=nil;epochArea=nil;lastAnchorTime=nil
            minimumAnchorTime=max(minimumAnchorTime,time)
        }
        // A mesh belongs to the tracked coordinate frame that produced it.
        // After head loss, require a fresh map before restoring game opacity.
        if automatic && !headNow {
            anchorArea=nil;epochArea=nil
            // Regaining head tracking cannot restore World Sensing permission
            // or restart a failed scanner. Keep its failure until a current
            // scanner callback or new session actually reports recovery.
            if scanIssue != .unavailable {scanIssue = .learning}
        }
        provider=running;head=headNow;changed(tracking:true)
    }
    mutating func rendererReady(_ ready:Bool,session token:UInt64) {
        guard isCurrent(token),renderer != ready else{return};renderer=ready;changed(tracking:true)
    }
    mutating func recenter(session token:UInt64) {
        guard isCurrent(token) else{return}
        // The host's virtual recenter must cancel intent, not move the room.
        epochArea=anchorArea;changed(tracking:true)
    }
    // A Digital Crown recenter changes ARKit's origin, unlike virtual travel.
    // Neither the old map nor a scan started during the fade may cross it.
    mutating func worldRecenter(began:Bool,at time:Double,session token:UInt64) {
        guard isCurrent(token),time.isFinite,time>=minimumWorldObservationTime else{return}
        if began && worldRecentering {return}
        worldRecentering=began;head=false
        anchorArea=nil;epochArea=nil;lastAnchorTime=nil;automaticRoomID=nil
        minimumAnchorTime=max(minimumAnchorTime,time)
        minimumWorldObservationTime=time;worldOriginRevision &+= 1
        if scanIssue != .unavailable {scanIssue = .learning}
        changed(tracking:true)
    }
    mutating func observe(id:UUID,matrix:simd_float4x4,tracked:Bool,removed:Bool,
                         at time:Double,session token:UInt64) {
        guard !automatic,!worldRecentering,isCurrent(token),provider,id==anchorID,time.isFinite,time>=minimumAnchorTime,
              lastAnchorTime.map({time>$0}) ?? true else{return}
        lastAnchorTime=time
        let next=removed || !tracked ? nil:KleptonRoomArea(worldFromArea:matrix)
        var context=(anchorArea == nil) != (next == nil)
        if let baseline=epochArea,let next {
            let delta=baseline.worldFromArea.inverse*next.worldFromArea
            let q=simd_normalize(simd_quatf(delta))
            context = context || simd_length(SIMD3(delta[3].x,delta[3].y,delta[3].z))>0.05
                || 2*acos(min(1,abs(q.real)))>0.05
        }
        anchorArea=next
        if context || epochArea == nil || next == nil {epochArea=next}
        changed(context:context)
    }
    @discardableResult mutating func restoreCurrentSnapshot(id:UUID,matrix:simd_float4x4,tracked:Bool,
        expectedRevision:UInt64,at now:Double,session token:UInt64)->Bool {
        guard !automatic,!worldRecentering,isCurrent(token),configured,provider,head,anchorArea==nil,id==anchorID,
              revision==expectedRevision,tracked,now.isFinite,now>=minimumAnchorTime,
              let restored=KleptonRoomArea(worldFromArea:matrix) else{return false}
        anchorArea=restored;epochArea=restored;changed()
        // Query time is not the observation timestamp. Keep lastAnchorTime so
        // a queued genuine tracking-loss update can still override this result.
        return true
    }
    @discardableResult mutating func installAutomaticArea(_ area:KleptonRoomArea,roomID:UUID,expectedGeneration:UInt64,session token:UInt64)->Bool {
        guard isCurrent(token),!worldRecentering,automatic,useRoom,provider,head,generation==expectedGeneration else{return false}
        let context=anchorArea==nil || automaticRoomID != roomID
        anchorArea=area;epochArea=area;automaticRoomID=roomID;scanIssue = .learning;changed(context:context);return true
    }
    @discardableResult mutating func invalidateAutomatic(unavailable:Bool,issue:KleptonRoomScanIssue?=nil,
        expectedGeneration:UInt64?=nil,session token:UInt64)->Bool {
        let next=issue ?? (unavailable ? .unavailable:.learning)
        // A completed scan may belong to the frame before tracking loss or
        // recentering, just like a successful map. Live provider failures omit
        // this generation and still invalidate immediately.
        guard isCurrent(token),automatic,useRoom,
              expectedGeneration.map({$0==generation}) ?? true else{return false}
        guard anchorArea != nil || scanIssue != next else{return true}
        anchorArea=nil;epochArea=nil;scanIssue=next;changed();return true
    }
}

// Adding an anchor and receiving a tracked observation are separate async
// operations. Neither is allowed to leave setup waiting indefinitely. The
// owner must still reject late callbacks by session and anchor ID after expiry.
struct KleptonRoomAnchorDeadline {
    static let timeout:Double=12
    private var request:(id:UUID,token:UInt64,start:Double)?
    mutating func arm(_ id:UUID,session token:UInt64,at now:Double) {
        request=(id,token,now)
    }
    mutating func cancel(_ id:UUID,session token:UInt64) {
        guard let request,request.id==id,request.token==token else{return}
        self.request=nil
    }
    mutating func expire(session token:UInt64,at now:Double)->UUID? {
        guard let request,request.token==token else{return nil}
        guard !request.start.isFinite || !now.isFinite || now<request.start || now-request.start>=Self.timeout else{return nil}
        self.request=nil;return request.id
    }
}

// Shared by the live setup UI and host tests: add completion alone is never
// enough. A later untracked/removed observation supersedes an earlier good one.
struct KleptonRoomSaveTransaction {
    private(set) var token:UInt64=0
    private(set) var active=false
    private(set) var pending:UUID?
    private var added=false,tracked=false,sensors=false
    private var observationTime:Double?
    mutating func begin(_ token:UInt64){self = .init();self.token=token;active=true}
    func isCurrent(_ token:UInt64)->Bool {active && self.token==token}
    mutating func stop(_ token:UInt64)->UUID? {
        guard isCurrent(token) else{return nil};let abandoned=pending;active=false;pending=nil;return abandoned
    }
    mutating func availability(_ value:Bool,token:UInt64) {
        guard isCurrent(token) else{return};sensors=value
        if !value {tracked=false}
    }
    mutating func request(_ id:UUID,token:UInt64)->Bool {
        guard isCurrent(token),sensors,pending==nil else{return false}
        pending=id;added=false;tracked=false;observationTime=nil;return true
    }
    mutating func acknowledge(_ id:UUID,token:UInt64) {
        guard isCurrent(token),pending==id else{return};added=true
    }
    mutating func abandon(_ token:UInt64)->UUID? {
        guard isCurrent(token) else{return nil};let id=pending;pending=nil;added=false;tracked=false;return id
    }
    @discardableResult mutating func observe(_ id:UUID,tracked:Bool,removed:Bool,at time:Double,token:UInt64)->Bool {
        guard isCurrent(token),pending==id,time.isFinite,observationTime.map({time>$0}) ?? true else{return false}
        observationTime=time;self.tracked=tracked && !removed
        if removed {pending=nil;added=false};return true
    }
    mutating func takeCommit(_ token:UInt64)->UUID? {
        guard isCurrent(token),sensors,added,tracked,let id=pending else{return nil}
        pending=nil;return id
    }
}

// A pose read may finish after recenter, tracking interruption or replacement.
// Publication must share the lifecycle lock, including the final check. The
// controller publisher reads room state again, so same-thread access is reentrant.
// Bodies must be synchronous; ARKit queries and detached work stay outside.
enum KleptonRoomObservationDisposition {case current,superseded,retired}
final class KleptonRoomPublicationGate:@unchecked Sendable {
    private let mutex=NSRecursiveLock()
    func withLock<T>(_ body:()->T)->T {
        mutex.lock();defer{mutex.unlock()};return body()
    }
    @discardableResult func publish(check:()->KleptonRoomObservationDisposition,
        accepted:()->Void,superseded:()->Void)->KleptonRoomObservationDisposition {
        withLock {
            let result=check()
            switch result {
            case .current:accepted()
            case .superseded:superseded()
            case .retired:break // An old owner cannot reset a replacement's input.
            }
            return result
        }
    }
}
