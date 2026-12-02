import Foundation
#if KL_ALYX_LAUNCHER

// Constructed once, without opening files or arming recording. Capture.shared
// only stores its callback during initialization, so reading its lifetime here
// does not recursively deliver a lifecycle event.
final class KleptonFireTraceIntegration:@unchecked Sendable {
    static let shared=KleptonFireTraceIntegration()
    let collector:KleptonFireTraceCollector
    let native:KleptonFireTraceNative
    private let buildIdentityAvailable:Bool
    private init() {
        let capture=KleptonPewTraceCapture.shared
        let calibration=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("hand-calibration",isDirectory:true)
        var raw=klvr_fire_build_identity()
        let available=klvr_fire_build_identity_get(&raw)==1
        func digest<T>(_ tuple:T)->String? {
            withUnsafeBytes(of:tuple) {bytes in
                guard bytes.count==65,bytes[64]==0,
                      bytes.prefix(64).allSatisfy({(48...57).contains($0)||(97...102).contains($0)}) else{return nil}
                return String(decoding:bytes.prefix(64),as:UTF8.self)
            }
        }
        let compiled=KleptonFireTraceBuildConfiguration.Compiled(schema:raw.schema,bytes:raw.bytes,
            available:available ? raw.available:0,sourceCount:raw.source_count,
            sourceSHA256:digest(raw.source_sha256),provenanceSHA256:digest(raw.provenance_sha256),buildSHA256:digest(raw.build_sha256))
        let qualifiedIdentity=KleptonFireTraceBuildConfiguration.identity(compiled:compiled,info:Bundle.main.infoDictionary ?? [:])
        buildIdentityAvailable=qualifiedIdentity != nil
        let identity=qualifiedIdentity ?? .init(encoderSchema:"klepton_fire_native_explicit_v1")
        collector=KleptonFireTraceCollector(recorderLifetime:capture.recorderLifetime,
            directory:calibration.appendingPathComponent("fire-traces",isDirectory:true),
            recognizerDirectory:calibration.appendingPathComponent("pew-traces",isDirectory:true),backend:.live(identity:identity))
        native=KleptonFireTraceNative(collector:collector)
    }
    func receive(_ event:KleptonPewTraceCapture.LifecycleEvent) {collector.receive(event)}

    var canArm:Bool {buildIdentityAvailable && KleptonPewTraceCapture.shared.canArm && collector.status.contexts==0}
    var status:String {
        guard buildIdentityAvailable else{return "Shooting recording isn’t available in this build."}
        let capture=KleptonPewTraceCapture.shared,details=collector.status
        if capture.active {return capture.status}
        if details.cleanupExhausted>0 || (details.producerPending>0 && (details.outcomes.last?.producerPending ?? 0)>0) {
            return "Recording stopped early. Reopen Airlock before starting another shooting recording."
        }
        if details.contexts>0 {return "Finishing the local shooting recording."}
        guard let url=capture.lastSavedURL,
              let outcome=details.outcomes.last(where:{url.lastPathComponent.hasPrefix($0.session.sessionID+".pew.")}) else{return capture.status}
        return outcome.observationalComplete
            ? "Shooting recording saved on this headset."
            : "A partial shooting recording was saved on this headset."
    }
}
#endif
