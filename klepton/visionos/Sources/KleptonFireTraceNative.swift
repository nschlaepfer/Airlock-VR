import Foundation
#if KL_ALYX_LAUNCHER

// Native transport is always called exactly once. Capture only adds immutable
// observations after commit; it never selects or rewrites gameplay controls.
final class KleptonFireTraceNative:@unchecked Sendable {
    typealias Collector=KleptonFireTraceCollector
    typealias Capture=KleptonPewTraceCapture
    typealias Frame=KleptonFireTraceFrame
    typealias Issue=Collector.ProducerIssue
    struct FrameLease:Equatable,Sendable {
        let session:Capture.SessionIdentity,nativeEpoch:UInt64,startRevision:UInt64
        fileprivate init(session:Capture.SessionIdentity,nativeEpoch:UInt64,startRevision:UInt64) {
            self.session=session;self.nativeEpoch=nativeEpoch;self.startRevision=startRevision
        }
    }
    enum Stage:UInt32,Sendable {case earlyInvalidation=1,finalInvalidation=2}
    enum Source:UInt32,Sendable {
        case none=0,optical=1,controllerUnattributed=2,hostUnattributed=3,nullUnattributed=4,fakePublisherUnattributed=5
    }
    struct Policy:Equatable,Sendable {
        let known:UInt32,value:UInt32
        static let unknown=Policy()
        init(enabled:Bool?=nil,poseReady:Bool?=nil,blocked:Bool?=nil,reserved:Bool?=nil,
             interrupted:Bool?=nil,competing:Bool?=nil,opticalFire:Bool?=nil,invalidateHistory:Bool?=nil) {
            (known,value)=KleptonFireTraceNative.masks([enabled,poseReady,blocked,reserved,interrupted,competing,opticalFire,invalidateHistory])
        }
    }
    struct Observation:Equatable,Sendable {
        let known:UInt32,value:UInt32
        init(sourceFresh:Bool?=nil,hasCurrentPose:Bool?=nil,anchorTracked:Bool?=nil,
             inputRevisionChanged:Bool?=nil,weaponRoleChanged:Bool?=nil) {
            (known,value)=KleptonFireTraceNative.masks([sourceFresh,hasCurrentPose,anchorTracked,inputRevisionChanged,weaponRoleChanged])
        }
    }
    struct Context:Sendable {
        var early:Policy = .unknown,final:Policy = .unknown,observation:Observation = .init()
        var source:Source = .optical,scripted=false,synthetic=false
        var frameOrdinal:UInt64=0
    }
    struct MutationResult:Sendable {
        let committed:Bool,nativeAppendResult:Int32?
    }
    private let collector:Collector
    private var session:KleptonFireTraceSession {collector.session}
    init(collector:Collector) {self.collector=collector}

    private static func masks(_ values:[Bool?])->(UInt32,UInt32) {
        var known:UInt32=0,value:UInt32=0
        for (i,v) in values.enumerated() {if let v {known |= 1 << i;if v {value |= 1 << i}}}
        return(known,value)
    }
    // Call once after beginIfReady, before this invocation's resets/mutations.
    // A returned lease is a fixed identity, never a query for a later epoch.
    func beginFrame(owner:UUID)->FrameLease? {
        let state=session.status
        guard !state.revisionExhausted,let s=state.activeSession,s.owner==owner,
              s.recorderLifetime==session.recorderLifetime,s.identity.valid,
              let e=state.activeEpoch,e>0,e<UInt64.max,
              let record=state.records.first(where:{$0.session==s && $0.nativeEpoch==e}),
              let revision=record.startRevision,revision>0 else{return nil}
        return .init(session:s,nativeEpoch:e,startRevision:revision)
    }
    private func stillActive(_ lease:FrameLease)->Bool {
        let state=session.status
        return !state.revisionExhausted && state.activeSession==lease.session && state.activeEpoch==lease.nativeEpoch
            && state.records.contains{$0.session==lease.session && $0.nativeEpoch==lease.nativeEpoch && $0.startRevision==lease.startRevision}
    }
    private func tag(_ operation:Capture.AcceptedOperation,hand:Int,lease:FrameLease)->klvr_input_operation_tag? {
        guard operation.hand==hand,operation.owner==lease.session.owner,
              operation.sequence>0,operation.sequence<UInt64.max,
              let admitted=session.lease(for:operation),admitted.nativeEpoch==lease.nativeEpoch,
              admitted.recorderLifetime==lease.session.recorderLifetime,admitted.startRevision==lease.startRevision else{return nil}
        return .init(capture_epoch:lease.nativeEpoch,operation_sequence:operation.sequence,hand:UInt32(hand),
                     kind:operation.kind == .update ? 1:2)
    }
    private func makeContext(_ values:Context,stage:UInt32,hand:Int,frame:Frame.Snapshot?,lease:FrameLease,
                             issue:inout Issue?)->klvr_fire_trace_producer_context {
        var c=klvr_fire_trace_producer_context()
        c.schema=UInt32(KLVR_FIRE_TRACE_SCHEMA);c.bytes=UInt32(MemoryLayout.size(ofValue:c));c.stage=stage
        c.frame_ordinal=values.frameOrdinal;c.source_kind=values.source.rawValue
        c.source_flags=(values.scripted ? 1:0)|(values.synthetic ? 2:0)
        c.early_policy_known_mask=values.early.known;c.early_policy_value_mask=values.early.value
        c.final_policy_known_mask=values.final.known;c.final_policy_value_mask=values.final.value
        c.observation_known_mask=values.observation.known;c.observation_value_mask=values.observation.value
        guard let frame else{return c} // explicit unattributed source, never old optical refs
        c.attempted_mask=frame.attempted
        if frame.chronologyInvalid {c.flags=UInt32(KLVR_FIRE_PRODUCER_CHRONOLOGY_INVALID);issue = .chronologyInvalid}
        var refs=Array(repeating:klvr_fire_trace_producer_ref(),count:4)
        for slot in Frame.Slot.allCases {
            guard frame.attempted & slot.bit != 0 else{continue}
            refs[slot.rawValue].status=UInt32(KLVR_FIRE_REF_NOT_ACCEPTED)
            guard !frame.chronologyInvalid,let op=frame.reference(slot) else{continue}
            guard op.kind==slot.kind,let t=tag(op,hand:hand,lease:lease) else{issue = issue ?? .refusedReference;continue}
            refs[slot.rawValue].status=UInt32(KLVR_FIRE_REF_SUPPLIED);refs[slot.rawValue].tag=t
        }
        withUnsafeMutablePointer(to:&c.refs) {$0.withMemoryRebound(to:klvr_fire_trace_producer_ref.self,capacity:4) {p in
            for i in 0..<4 {p[i]=refs[i]}
        }}
        c.primary.status=frame.attempted==0 ? UInt32(KLVR_FIRE_REF_ABSENT):UInt32(KLVR_FIRE_REF_NOT_ACCEPTED)
        if !frame.chronologyInvalid,let primary=frame.primary {
            if let t=tag(primary,hand:hand,lease:lease),refs.contains(where:{
                $0.status==UInt32(KLVR_FIRE_REF_SUPPLIED) && Self.equal($0.tag,t)
            }) {c.primary.status=UInt32(KLVR_FIRE_REF_SUPPLIED);c.primary.tag=t}
            else {issue = issue ?? .refusedReference}
        }
        return c
    }
    private static func equal(_ a:klvr_input_operation_tag,_ b:klvr_input_operation_tag)->Bool {
        a.capture_epoch==b.capture_epoch && a.operation_sequence==b.operation_sequence && a.hand==b.hand && a.kind==b.kind
    }
    // The closure is synchronous and called once, even with no recorder, no
    // lease, refused admission, failed acceptance, or an expired native epoch.
    private func mutate(hand:Int,lease:FrameLease?,frame:Frame.Snapshot?,stage:UInt32,values:Context,
        commit:(UnsafePointer<kl_ovrp_input_operation_tag>?,UnsafeMutablePointer<kl_ovrp_input_packet>)->Int32)->MutationResult {
        guard let lease else {var packet=kl_ovrp_input_packet();return .init(committed:commit(nil,&packet) != 0,nativeAppendResult:nil)}
        guard let ticket=collector.beginProducer(session:lease.session,epoch:lease.nativeEpoch,startRevision:lease.startRevision) else {
            var packet=kl_ovrp_input_packet();return .init(committed:commit(nil,&packet) != 0,nativeAppendResult:nil)
        }
        var issue:Issue?
        defer{collector.endProducer(ticket,issue:issue)}
        guard (0...1).contains(hand),frame.map({$0.owner==lease.session.owner && $0.hand==hand}) ?? true else {
            issue = .refusedReference
            var packet=kl_ovrp_input_packet();return .init(committed:commit(nil,&packet) != 0,nativeAppendResult:nil)
        }
        guard stillActive(lease) else {
            issue = .leaseExpired
            var packet=kl_ovrp_input_packet();return .init(committed:commit(nil,&packet) != 0,nativeAppendResult:nil)
        }
        var context=makeContext(values,stage:stage,hand:hand,frame:frame,lease:lease,issue:&issue)
        // Stop/rearm between individual qualifications cannot mix epochs.
        guard stillActive(lease) else {
            issue = .leaseExpired
            var packet=kl_ovrp_input_packet();return .init(committed:commit(nil,&packet) != 0,nativeAppendResult:nil)
        }
        var packet=kl_ovrp_input_packet(),transportTag=kl_ovrp_input_operation_tag()
        let supplied=context.primary.status==UInt32(KLVR_FIRE_REF_SUPPLIED)
        if supplied {
            let t=context.primary.tag
            transportTag = .init(capture_epoch:t.capture_epoch,operation_sequence:t.operation_sequence,hand:t.hand,kind:t.kind)
        }
        let committed:Int32
        if supplied {committed=withUnsafePointer(to:&transportTag) {commit($0,&packet)}}
        else {committed=commit(nil,&packet)}
        guard committed != 0 else {issue = .commitRefused;return .init(committed:false,nativeAppendResult:nil)}
        let result=klvr_fire_trace_append_producer(lease.nativeEpoch,&packet,&context)
        if result==Int32(KLVR_FIRE_PRODUCER_NOT_RESERVED) {issue = .nativeAppendNotReserved}
        else if result==Int32(KLVR_FIRE_PRODUCER_REFUSED_REFERENCE) {issue = .refusedReference}
        else if result != Int32(KLVR_FIRE_PRODUCER_RESERVED) {issue = .nativeAppendInvalid}
        return .init(committed:true,nativeAppendResult:result)
    }
    @discardableResult func invalidate(hand:Int,lease:FrameLease?,frame:Frame.Snapshot?,stage:Stage,context:Context)->MutationResult {
        mutate(hand:hand,lease:lease,frame:frame,stage:stage.rawValue,values:context) {tag,packet in
            kl_ovrp_invalidate_optical_fire_traced(Int32(exactly:hand) ?? -1,tag,packet)
        }
    }
    @discardableResult func publish(hand:Int,buttons:UInt32,touches:UInt32,indexTrigger:Float,handTrigger:Float,
        stickX:Float,stickY:Float,lease:FrameLease?,frame:Frame.Snapshot?,context:Context)->MutationResult {
        mutate(hand:hand,lease:lease,frame:frame,stage:UInt32(KLVR_FIRE_PRODUCER_FINAL_PUBLISH),values:context) {tag,packet in
            kl_ovrp_set_controller_input_traced(Int32(exactly:hand) ?? -1,buttons,touches,indexTrigger,handTrigger,stickX,stickY,tag,packet)
        }
    }
}

extension KleptonFireTraceCollector.Backend {
    // Session.begin invokes only arm (no input mutex); ordered configuration is
    // requested separately on the collector executor after lifecycle unlock.
    static func live(identity:KleptonFireTraceCollector.NativeIdentity)->Self {
        func valid(_ digest:String?)->Bool {
            guard let digest,digest.utf8.count==64,digest.contains(where:{$0 != "0"}) else{return false}
            return digest.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
        }
        // BuildConfiguration must first compare the compiled getters with the
        // signed plist/kit. This final shape guard admits no missing defaults.
        let qualified=identity.encoderSchema==KleptonFireTraceNativeCodec.encoderSchema &&
            [identity.nativeSourceSHA256,identity.nativeKitSHA256,identity.nativeBuildSHA256,identity.nativeProvenanceSHA256].allSatisfy(valid)
        return .init(identity:identity,begin:{_ in guard qualified else{return nil};var e:UInt64=0;return klvr_fire_trace_arm(&e) != 0 ? e:nil},
              stop:{qualified && klvr_fire_trace_stop($0) != 0},
              status:{qualified ? KleptonFireTraceNativeCodec.status($0):.failure(.unavailable)},
              read:{qualified ? KleptonFireTraceNativeCodec.read($0):.failure(.unavailable)},
              close:{qualified && klvr_fire_trace_close($0) != 0},
              snapshot:{qualified ? klvr_input_fire_trace_snapshot($0):0})
    }
}

// Collector-thread only: native read releases its queue gate before any JSON
// work. Every field is named explicitly. No native memory/padding is serialized.
enum KleptonFireTraceNativeCodec {
    typealias Collector=KleptonFireTraceCollector
    static let encoderSchema="klepton_fire_native_explicit_v1"
    enum Failure:Error {case invalidEvent}
    private static func u(_ v:UInt64)->String {String(v)}
    private static func h32(_ v:UInt32)->String {String(format:"%08x",v)}
    private static func h64(_ v:UInt64)->String {String(format:"%016llx",v)}
    private static func values<T,E>(_ tuple:T,_ type:E.Type,_ count:Int)->[E] {
        withUnsafePointer(to:tuple) {$0.withMemoryRebound(to:E.self,capacity:count) {Array(UnsafeBufferPointer(start:$0,count:count))}}
    }
    private static func digest<T>(_ tuple:T)->String {values(tuple,UInt8.self,32).map{String(format:"%02x",$0)}.joined()}
    private static func tag(_ t:klvr_input_operation_tag)->[String:Any] {
        ["capture_epoch":u(t.capture_epoch),"operation_sequence":u(t.operation_sequence),"hand":t.hand,"kind":t.kind]
    }
    private static func tag(_ t:kl_ovrp_input_operation_tag)->[String:Any] {
        ["capture_epoch":u(t.capture_epoch),"operation_sequence":u(t.operation_sequence),"hand":t.hand,"kind":t.kind]
    }
    private static func raw(_ c:klvr_raw_input_controls)->[String:Any] {
        ["buttons":c.buttons,"touches":c.touches,"neartouches":c.neartouches,
         "index_trigger_bits":h32(c.index_trigger.bitPattern),"hand_trigger_bits":h32(c.hand_trigger.bitPattern),
         "stick_x_bits":h32(c.stick_x.bitPattern),"stick_y_bits":h32(c.stick_y.bitPattern)]
    }
    private static func raw(_ c:kl_ovrp_input_controls)->[String:Any] {
        ["buttons":c.buttons,"touches":c.touches,"neartouches":c.neartouches,
         "index_trigger_bits":h32(c.index_trigger.bitPattern),"hand_trigger_bits":h32(c.hand_trigger.bitPattern),
         "stick_x_bits":h32(c.stick_x.bitPattern),"stick_y_bits":h32(c.stick_y.bitPattern)]
    }
    private static func packet(_ p:kl_ovrp_input_packet)->[String:Any] {
        ["controls":raw(p.controls),"hand":p.hand,"packet_revision":u(p.packet_revision),
         "fire_press_sequence":u(p.fire_press_sequence),"edge_origin_revision":u(p.edge_origin_revision),
         "fire_press_time_bits":h64(p.fire_press_time.bitPattern),"publication_tag":tag(p.publication_tag),
         "edge_origin_tag":tag(p.edge_origin_tag),"mutation_kind":p.mutation_kind,"provenance_flags":p.provenance_flags,
         "publication_tag_status":p.publication_tag_status,"edge_tag_status":p.edge_tag_status]
    }
    private static func provenance(_ p:klvr_input_provenance)->[String:Any] {
        ["published_raw":raw(p.published_raw),"effective_raw":raw(p.effective_raw),"packet_revision":u(p.packet_revision),
         "edge_origin_revision":u(p.edge_origin_revision),"sampled_fire_press_sequence":u(p.sampled_fire_press_sequence),
         "fire_press_time_bits":h64(p.fire_press_time_bits),"sampled_press_age_bits":h64(p.sampled_press_age_bits),
         "publication_tag":tag(p.publication_tag),"edge_origin_tag":tag(p.edge_origin_tag),"packet_hand":p.packet_hand,
         "mutation_kind":p.mutation_kind,"transport_flags":p.transport_flags,"publication_tag_status":p.publication_tag_status,
         "edge_tag_status":p.edge_tag_status,"script_flags":p.script_flags,"script_overlay_changed_mask":p.script_overlay_changed_mask,
         "source_kind":p.source_kind,"sample_flags":p.sample_flags,"attribution_flags":p.attribution_flags]
    }
    private static func controller(_ c:klvr_controller)->[String:Any] {
        ["connected":c.connected,"buttons":c.buttons,"touches":c.touches,"trigger_bits":h32(c.trigger.bitPattern),
         "grip_bits":h32(c.grip.bitPattern),"stick_bits":values(c.stick,Float.self,2).map{h32($0.bitPattern)},
         "optical_source":c.optical_source,"optical_interruption":u(c.optical_interruption),
         "optical_fire_press_sequence":u(c.optical_fire_press_sequence),"optical_fire_press_age_bits":h64(c.optical_fire_press_age.bitPattern),
         "input_provenance":provenance(c.input_provenance)]
    }
    private static func edge(_ e:klvr_fire_trace_edge)->[String:Any] {
        ["sequence":u(e.sequence),"packet_revision":u(e.packet_revision),"press_time_bits":h64(e.press_time_bits),
         "supplied_tag":tag(e.supplied_tag),"transport_flags":e.transport_flags,"tag_status":e.tag_status,
         "attribution_flags":e.attribution_flags,"known":e.known]
    }
    private static func delivery(_ d:klvr_fire_trace_delivery)->[String:Any] {
        ["seen":u(d.seen),"delivered":u(d.delivered),"pending":u(d.pending),"held":d.held]
    }
    private static func cache(_ c:klvr_fire_trace_cache)->[String:Any] {
        ["active":c.active,"state":c.state,"changed":c.changed,"selected_hand_plus_one":c.selected_hand_plus_one,
         "selected_component":c.selected_component,"retained_origin":u(c.retained_origin),"update_time_bits":h64(c.update_time_bits)]
    }
    private static func hand(_ t:klvr_fire_trace_hand)->[String:Any] {
        ["sampled":controller(t.sampled),"before":delivery(t.before),"after":delivery(t.after),
         "sampled_edge":edge(t.sampled_edge),"delivered_before":edge(t.delivered_before),"pending_before":edge(t.pending_before),
         "delivered_after":edge(t.delivered_after),"pending_after":edge(t.pending_after),"gates":t.gates,
         "ready_before":t.ready_before,"ready_after":t.ready_after,"room_wait_before":t.room_wait_before,
         "room_wait_after":t.room_wait_after,"rebind_wait_before":t.rebind_wait_before,"rebind_wait_after":t.rebind_wait_after,
         "delivery_result":t.delivery_result,"delivery_class":t.delivery_class]
    }
    private static func evaluation(_ e:klvr_fire_trace_evaluation)->[String:Any] {
        ["now_bits":h64(e.now_bits),"previous_update_bits":h64(e.previous_update_bits),"room_epoch":u(e.room_epoch),
         "runtime_token":e.runtime_token,"room_state":e.room_state,"room_epoch_changed":e.room_epoch_changed,
         "weapon_hand":e.weapon_hand,"weapon_hands":e.weapon_hands,"dominant":e.dominant,"pending_dominant":e.pending_dominant,
         "supports_dominant":e.supports_dominant,"hand":values(e.hand,klvr_fire_trace_hand.self,2).map(hand),
         "cache":values(e.cache,klvr_fire_trace_cache.self,3).map(cache)]
    }
    private static func query(_ q:klvr_fire_trace_query)->[String:Any] {
        ["evaluation_epoch":u(q.evaluation_epoch),"evaluation_id":u(q.evaluation_id),"restrict_to":u(q.restrict_to),
         "retained_origin":u(q.retained_origin),"now_bits":h64(q.now_bits),"runtime_token":q.runtime_token,
         "restriction_kind":q.restriction_kind,"restriction_accepted":q.restriction_accepted,"clock_sampled":q.clock_sampled,
         "evaluation_reference_status":q.evaluation_reference_status,"return_code":q.return_code,
         "active":q.active,"state":q.state,"changed":q.changed,"update_time_bits":h32(q.update_time_bits)]
    }
    private static func binding(_ b:klvr_fire_trace_binding)->[String:Any] {
        ["logical_hand":b.logical_hand,"physical_hand":b.physical_hand,"component":b.component,"sub":b.sub,
         "dpad_click":b.dpad_click,"fixed_hand":b.fixed_hand,"constant_bits":h32(b.constant_bits),
         "on_bits":h32(b.on_bits),"off_bits":h32(b.off_bits),"latch":b.latch,"prev":b.prev,"double_held":b.double_held,
         "sampled_active":b.sampled_active,"awaits_release":b.awaits_release,
         "sampled_bits":values(b.sampled_bits,UInt32.self,3).map(h32),"last_press_bits":h64(b.last_press_bits)]
    }
    private static func identity(_ i:klvr_fire_runtime_identity)->[String:Any] {
        ["schema":i.schema,"bytes":i.bytes,"status":i.status,"flags":i.flags,"selection_kind":i.selection_kind,
         "selection_ordinal":i.selection_ordinal,"generation":u(i.generation),"manifest_bytes":u(i.manifest_bytes),
         "binding_bytes":u(i.binding_bytes),"manifest_sha256":digest(i.manifest_sha256),
         "binding_sha256":digest(i.binding_sha256),"static_fire_routes_sha256":digest(i.static_fire_routes_sha256),
         "manifest_hash_available":i.flags&1 != 0,"binding_hash_available":i.flags&2 != 0,"routes_hash_available":i.flags&8 != 0]
    }
    private static func config(_ c:klvr_fire_trace_config)throws->[String:Any] {
        guard c.schema==UInt32(KLVR_FIRE_TRACE_SCHEMA),c.bytes==MemoryLayout<klvr_fire_trace_config>.size,
              c.binding_count<=UInt32(KLVR_FIRE_TRACE_BINDINGS),c.binding_count<=c.binding_total else{throw Failure.invalidEvent}
        return ["schema":c.schema,"bytes":c.bytes,"flags":c.flags,"runtime_token":c.runtime_token,"generation":u(c.generation),
         "fire_type":c.fire_type,"fire_set_plus_one":c.fire_set_plus_one,"binding_count":c.binding_count,"binding_total":c.binding_total,
         "supports_dominant":c.supports_dominant,"dominant":c.dominant,"pending_dominant":c.pending_dominant,
         "hands_only_applied":c.hands_only_applied,"gamepad_any_known":c.gamepad_any_known,"gamepad_any":c.gamepad_any,
         "bindings":values(c.bindings,klvr_fire_trace_binding.self,Int(KLVR_FIRE_TRACE_BINDINGS)).prefix(Int(c.binding_count)).map(binding),
         "cache":values(c.cache,klvr_fire_trace_cache.self,3).map(cache),"last_evaluation_epoch":u(c.last_evaluation_epoch),
         "last_evaluation_id":u(c.last_evaluation_id),"last_evaluation_reference_status":c.last_evaluation_reference_status,
         "runtime_initialized":c.runtime_initialized,"identity":identity(c.identity)]
    }
    private static func reference(_ r:klvr_fire_trace_producer_ref)->[String:Any] {["tag":tag(r.tag),"status":r.status]}
    private static func producer(_ p:klvr_fire_trace_producer)->[String:Any] {
        let c=p.context
        return ["committed":packet(p.committed),"context":["schema":c.schema,"bytes":c.bytes,"stage":c.stage,
            "attempted_mask":c.attempted_mask,"frame_ordinal":u(c.frame_ordinal),"source_kind":c.source_kind,"source_flags":c.source_flags,
            "early_policy_known_mask":c.early_policy_known_mask,"early_policy_value_mask":c.early_policy_value_mask,
            "final_policy_known_mask":c.final_policy_known_mask,"final_policy_value_mask":c.final_policy_value_mask,
            "observation_known_mask":c.observation_known_mask,"observation_value_mask":c.observation_value_mask,"flags":c.flags,
            "refs":values(c.refs,klvr_fire_trace_producer_ref.self,4).map(reference),"primary":reference(c.primary)],
            "absent_mask":p.absent_mask,"not_accepted_mask":p.not_accepted_mask,"supplied_mask":p.supplied_mask,
            "publication_reference_status":p.publication_reference_status,"edge_reference_status":p.edge_reference_status]
    }
    static func encode(_ e:klvr_fire_trace_event)throws->Data {
        guard e.schema==UInt32(KLVR_FIRE_TRACE_SCHEMA),e.bytes==MemoryLayout<klvr_fire_trace_event>.size,
              e.epoch>0,e.epoch<UInt64.max,e.id>0 else{throw Failure.invalidEvent}
        let name:String,body:[String:Any]
        switch e.kind {
        case UInt32(KLVR_FIRE_TRACE_EVALUATION):name="fire_evaluation";body=evaluation(e.data.evaluation)
        case UInt32(KLVR_FIRE_TRACE_QUERY):name="fire_query";body=query(e.data.query)
        case UInt32(KLVR_FIRE_TRACE_CONFIG):name="config";body=try config(e.data.config)
        case UInt32(KLVR_FIRE_TRACE_PRODUCER_MUTATION):name="producer_mutation";body=producer(e.data.producer)
        default:throw Failure.invalidEvent
        }
        let row:[String:Any]=["schema":encoderSchema,"kind":"native_event","event_type":name,"native_schema":e.schema,
            "native_bytes":e.bytes,"native_kind":e.kind,"flags":e.flags,"native_epoch":u(e.epoch),"id":u(e.id),
            "config_generation":u(e.config_generation),"identity_complete":false,"data":body]
        let data=try JSONSerialization.data(withJSONObject:row,options:[.sortedKeys])
        guard data.count<=65536 else{throw Failure.invalidEvent};return data
    }
    static func status(_ epoch:UInt64)->Collector.StatusRead {
        guard epoch>0,epoch<UInt64.max else{return .failure(.wrongEpoch)}
        var s=klvr_fire_trace_status();guard klvr_fire_trace_get_status(epoch,&s) != 0 else{return .busy}
        guard s.schema==UInt32(KLVR_FIRE_TRACE_SCHEMA),s.bytes==MemoryLayout<klvr_fire_trace_status>.size,s.epoch==epoch,
              s.active<=1,s.quiescent<=1,s.drained<=1,s.closed<=1 else{return .failure(.invalidStatus)}
        return .status(.init(schema:s.schema,epoch:s.epoch,reserved:s.reserved,accepted:s.accepted,dropped:s.dropped,
            reservationDropped:s.reservation_dropped,inflight:s.inflight,queued:s.queued,counterLimit:s.counter_limit,
            active:s.active != 0,quiescent:s.quiescent != 0,drained:s.drained != 0,closed:s.closed != 0))
    }
    static func read(_ epoch:UInt64)->Collector.EventRead {
        guard epoch>0,epoch<UInt64.max else{return .failure(.wrongEpoch)}
        var e=klvr_fire_trace_event()
        if klvr_fire_trace_read(epoch,&e)==0 {
            switch status(epoch) {case .status(let s):return s.queued==0 ? .empty:.busy
            case .busy:return .busy;case .failure(let f):return .failure(f)}
        }
        guard e.epoch==epoch else{return .failure(.wrongEpoch)}
        var metadata:Collector.NativeConfigMetadata?
        if e.kind==UInt32(KLVR_FIRE_TRACE_CONFIG) {
            let c=e.data.config
            metadata = .init(schema:c.schema,flags:c.flags,runtimeToken:c.runtime_token,
                lastEvaluationReferenceStatus:c.last_evaluation_reference_status,identityStatus:c.identity.status,identityFlags:c.identity.flags,
                generation:c.generation,lastEvaluationEpoch:c.last_evaluation_epoch,lastEvaluationID:c.last_evaluation_id,
                identityGeneration:c.identity.generation,runtimeInitialized:c.runtime_initialized != 0)
        }
        do {return .event(.init(epoch:e.epoch,id:e.id,kind:e.kind,flags:e.flags,configGeneration:e.config_generation,payload:try encode(e),config:metadata))}
        catch Failure.invalidEvent {return .failure(.invalidEvent)}catch{return .failure(.encodingFailed)}
    }
}
#endif
