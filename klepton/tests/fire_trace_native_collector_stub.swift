import Foundation
// Focused bridge test boundary, not the production collector or persistence.
// Keep its agreed injected types identical; the real collector has separate tests.
final class KleptonFireTraceCollector:@unchecked Sendable {
    typealias Capture=KleptonPewTraceCapture
    struct NativeIdentity:Codable,Equatable,Sendable {
        let encoderSchema:String
        var nativeSourceSHA256:String?,nativeKitSHA256:String?,nativeBuildSHA256:String?,nativeProvenanceSHA256:String?
    }
    struct NativeConfigMetadata:Sendable {
        let schema,flags,runtimeToken,lastEvaluationReferenceStatus,identityStatus,identityFlags:UInt32
        let generation,lastEvaluationEpoch,lastEvaluationID,identityGeneration:UInt64
        let runtimeInitialized:Bool
    }
    struct NativeEvent:Sendable {
        let epoch,id:UInt64;let kind,flags:UInt32;let configGeneration:UInt64;let payload:Data
        let config:NativeConfigMetadata?
        init(epoch:UInt64,id:UInt64,kind:UInt32,flags:UInt32,configGeneration:UInt64,payload:Data,config:NativeConfigMetadata?=nil) {
            self.epoch=epoch;self.id=id;self.kind=kind;self.flags=flags;self.configGeneration=configGeneration;self.payload=payload;self.config=config
        }
    }
    struct NativeStatus:Codable,Equatable,Sendable {
        let schema:UInt32
        let epoch,reserved,accepted,dropped,reservationDropped,inflight,queued,counterLimit:UInt64
        let active,quiescent,drained,closed:Bool
    }
    enum NativeFailure:String,Codable,Sendable {case unavailable,wrongEpoch,invalidStatus,invalidEvent,encodingFailed}
    enum EventRead:Sendable {case event(NativeEvent),empty,busy,failure(NativeFailure)}
    enum StatusRead:Sendable {case status(NativeStatus),busy,failure(NativeFailure)}
    struct Backend:Sendable {
        let identity:NativeIdentity
        let begin:@Sendable (Capture.SessionIdentity)->UInt64?
        let stop:@Sendable (UInt64)->Bool
        let status:@Sendable (UInt64)->StatusRead
        let read:@Sendable (UInt64)->EventRead
        let close:@Sendable (UInt64)->Bool
        let snapshot:@Sendable (UInt64)->UInt64
    }
    enum ProducerIssue:String,Codable,Sendable {case chronologyInvalid,refusedReference,leaseExpired,commitRefused,nativeAppendNotReserved,nativeAppendInvalid}
    struct ProducerTicket:Sendable {let session:Capture.SessionIdentity;let epoch,startRevision,id:UInt64}
    let session:KleptonFireTraceSession
    let backend:Backend
    private let lock=NSLock()
    private(set) var issued:UInt64=0,ended:UInt64=0
    private(set) var issues=[ProducerIssue]()
    var refuseAdmission=false
    init(lifetime:UUID,backend:Backend) {
        self.backend=backend;session = .init(recorderLifetime:lifetime,native:.init(begin:backend.begin,stop:backend.stop))
    }
    func beginProducer(session s:Capture.SessionIdentity,epoch:UInt64,startRevision:UInt64)->ProducerTicket? {
        let state=session.status
        lock.lock();defer{lock.unlock()}
        guard !refuseAdmission,state.activeSession==s,state.activeEpoch==epoch else{return nil}
        issued+=1;return .init(session:s,epoch:epoch,startRevision:startRevision,id:issued)
    }
    func endProducer(_ ticket:ProducerTicket,issue:ProducerIssue?) {
        lock.lock();defer{lock.unlock()};ended+=1;if let issue {issues.append(issue)}
    }
    func reportFailure(session:Capture.SessionIdentity,epoch:UInt64,issue:ProducerIssue) {
        lock.lock();defer{lock.unlock()};issues.append(issue)
    }
}
