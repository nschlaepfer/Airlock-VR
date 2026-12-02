import Foundation
import CryptoKit
import simd

// Explicit opt-in local traces of the Pew update/reset boundary only. These
// values are copies, not a tracker reader, recorder enablement or control input.
// Coordinates remain exact consumed values: wrist normalization would change
// floating-point subtraction and cannot promise original-decision parity.
enum KleptonPewTrace {
    static let wireSchema=2
    static let legacyInputSchema="klepton_hand_sample_support_chain_v2"
    static let inputSchema="klepton_hand_sample_support_chain_and_orientation_v3"
    static func supportsInputSchema(_ value:String)->Bool {value==inputSchema || value==legacyInputSchema}
    private struct AnyKey:CodingKey {
        let stringValue:String
        var intValue:Int? {nil}
        init?(stringValue:String) {self.stringValue=stringValue}
        init?(intValue:Int) {return nil}
    }
    // Versioned observation shapes are closed: unknown fields cannot be
    // silently discarded and later described as faithful input replay.
    private static func checkKeys(_ decoder:Decoder,allowed:Set<String>,required:Set<String>)throws {
        let keys=Set(try decoder.container(keyedBy:AnyKey.self).allKeys.map(\.stringValue))
        guard keys.isSubset(of:allowed),required.isSubset(of:keys) else {throw CocoaError(.coderInvalidValue)}
    }
    typealias Word32=KleptonPewPew.TraceWord32
    typealias Word64=KleptonPewPew.TraceWord64
    enum Origin:String,Codable,Sendable {
        case deviceARKit="device_arkit",syntheticFixture="synthetic_fixture"
    }
    struct Identity:Codable,Equatable,Sendable {
        var sourceSHA256:String,settingsSHA256:String,build:String
        var platform="unspecified",compiler="unspecified"
        var valid:Bool {
            [sourceSHA256,settingsSHA256].allSatisfy{$0.utf8.count==64 && $0.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}}
                && !build.isEmpty && build.utf8.count<=128 && platform.utf8.count<=256 && compiler.utf8.count<=512
        }
        // A Mac replayer intentionally differs from visionOS. Build/platform
        // are recorded provenance; source/settings are the admission identity.
        func matchesRecognizer(_ other:Self)->Bool {sourceSHA256==other.sourceSHA256 && settingsSHA256==other.settingsSHA256}
    }
    struct Header:Codable,Equatable,Sendable {
        var identity:Identity
        var initialStates:[KleptonPewPew.TraceState]
        // Recorder-declared provenance, not attestation of a physical session.
        // Tests and ad-hoc constructors must never default to device evidence.
        var origin:Origin = .syntheticFixture
        var boundary="pew_update_reset_only"
        var clockDomain="CACurrentMediaTime_original_ieee754_bits"
        var inputSchema=KleptonPewTrace.inputSchema
        private enum CodingKeys:String,CodingKey {case identity,initialStates,origin,boundary,clockDomain,inputSchema}
        init(identity:Identity,initialStates:[KleptonPewPew.TraceState],origin:Origin = .syntheticFixture) {
            self.identity=identity;self.initialStates=initialStates;self.origin=origin
        }
        init(from decoder:Decoder)throws {
            let names:Set<String>=["identity","initialStates","origin","boundary","clockDomain","inputSchema"]
            try KleptonPewTrace.checkKeys(decoder,allowed:names,required:names)
            let c=try decoder.container(keyedBy:CodingKeys.self)
            identity=try c.decode(Identity.self,forKey:.identity)
            initialStates=try c.decode([KleptonPewPew.TraceState].self,forKey:.initialStates)
            origin=try c.decode(Origin.self,forKey:.origin)
            boundary=try c.decode(String.self,forKey:.boundary);clockDomain=try c.decode(String.self,forKey:.clockDomain)
            inputSchema=try c.decode(String.self,forKey:.inputSchema)
            guard KleptonPewTrace.supportsInputSchema(inputSchema) else {throw CocoaError(.coderInvalidValue)}
        }
    }
    struct Point:Codable,Equatable,Sendable {
        var x:Word32,y:Word32,z:Word32
        init(_ p:SIMD3<Float>) {x=Word32(p.x);y=Word32(p.y);z=Word32(p.z)}
        private enum CodingKeys:String,CodingKey {case x,y,z}
        init(from decoder:Decoder)throws {
            try KleptonPewTrace.checkKeys(decoder,allowed:["x","y","z"],required:["x","y","z"])
            let c=try decoder.container(keyedBy:CodingKeys.self)
            x=try c.decode(Word32.self,forKey:.x);y=try c.decode(Word32.self,forKey:.y);z=try c.decode(Word32.self,forKey:.z)
        }
        var value:SIMD3<Float> {SIMD3(x.floatValue,y.floatValue,z.floatValue)}
    }
    struct Finger:Codable,Equatable,Sendable {
        var base:Point?,knuckle:Point?,tip:Point?,middle:Point?,distal:Point?
        private enum CodingKeys:String,CodingKey {case base,knuckle,tip,middle,distal}
        init(_ f:KleptonFingerSample) {
            base=f.base.map(Point.init);knuckle=f.knuckle.map(Point.init);tip=f.tip.map(Point.init)
            middle=f.middle.map(Point.init);distal=f.distal.map(Point.init)
        }
        init(from decoder:Decoder)throws {
            try KleptonPewTrace.checkKeys(decoder,allowed:["base","knuckle","tip","middle","distal"],required:["middle","distal"])
            let c=try decoder.container(keyedBy:CodingKeys.self)
            base=try c.decodeIfPresent(Point.self,forKey:.base);knuckle=try c.decodeIfPresent(Point.self,forKey:.knuckle)
            tip=try c.decodeIfPresent(Point.self,forKey:.tip);middle=try c.decodeIfPresent(Point.self,forKey:.middle)
            distal=try c.decodeIfPresent(Point.self,forKey:.distal)
        }
        func encode(to encoder:Encoder)throws {
            var c=encoder.container(keyedBy:CodingKeys.self)
            try c.encodeIfPresent(base,forKey:.base);try c.encodeIfPresent(knuckle,forKey:.knuckle);try c.encodeIfPresent(tip,forKey:.tip)
            if let middle {try c.encode(middle,forKey:.middle)} else {try c.encodeNil(forKey:.middle)}
            if let distal {try c.encode(distal,forKey:.distal)} else {try c.encodeNil(forKey:.distal)}
        }
        var value:KleptonFingerSample {.init(base:base?.value,knuckle:knuckle?.value,tip:tip?.value,middle:middle?.value,distal:distal?.value)}
    }
    // Supplemental observations only. Neither Sample.value() nor replay passes
    // these rotations into the recognizer. No provider/clock/IO is read here.
    struct JointRotations:Codable,Equatable,Sendable {
        static let selectedSlots=[1,6,7,8,9,10,12,22]
        static let selectedMask=selectedSlots.reduce(UInt32(0)){$0 | (UInt32(1)<<$1)}
        static let unitTolerance:Double=0.0001
        struct Joint:Codable,Equatable,Sendable {
            let joint:Int
            let x,y,z,w:Word32
            private enum CodingKeys:String,CodingKey {case joint,x,y,z,w}
            fileprivate init(joint:Int,quaternion:SIMD4<Float>) {
                self.joint=joint;x=Word32(quaternion.x);y=Word32(quaternion.y)
                z=Word32(quaternion.z);w=Word32(quaternion.w)
            }
            init(from decoder:Decoder)throws {
                try KleptonPewTrace.checkKeys(decoder,allowed:["joint","x","y","z","w"],required:["joint","x","y","z","w"])
                let c=try decoder.container(keyedBy:CodingKeys.self)
                joint=try c.decode(Int.self,forKey:.joint);x=try c.decode(Word32.self,forKey:.x)
                y=try c.decode(Word32.self,forKey:.y);z=try c.decode(Word32.self,forKey:.z);w=try c.decode(Word32.self,forKey:.w)
            }
            fileprivate var isFiniteUnit:Bool {
                let values=[x,y,z,w].map{Double($0.floatValue)}
                return values.allSatisfy(\.isFinite) && abs(values.reduce(0){$0+$1*$1}-1)<=JointRotations.unitTolerance
            }
        }
        let schema:Int
        let source,representation:String
        let valid,tracked:UInt32
        let joints:[Joint]
        // Live factory products remain bound to the consumed positions. This
        // internal check is not wire provenance or proof of the original frame
        // after decoding; equality concerns the serialized observation only.
        private let sourcePoints:[Point?]?
        private enum CodingKeys:String,CodingKey {case schema,source,representation,valid,tracked,joints}

        init?(joints frame:KleptonHandJoints,sample:KleptonHandSample) {
            guard let points=Self.selectedPoints(sample),sample.trackedJointMask==frame.tracked,
                  points==Self.selectedSlots.map({frame.point($0).map(Point.init)}) else{return nil}
            schema=1;source="unpredicted_validated_joint_frame";representation="world_xyzw_ieee754"
            let selectedValid=frame.valid & Self.selectedMask
            valid=selectedValid;tracked=frame.tracked & Self.selectedMask
            joints=Self.selectedSlots.filter{selectedValid & (UInt32(1)<<$0) != 0}.map {slot in
                let offset=slot*7
                return Joint(joint:slot,quaternion:SIMD4(frame.poses[offset+3],frame.poses[offset+4],frame.poses[offset+5],frame.poses[offset+6]))
            }
            sourcePoints=points
            guard isStructurallyValid,matches(sample) else{return nil}
        }
        init(from decoder:Decoder)throws {
            let keys:Set<String>=["schema","source","representation","valid","tracked","joints"]
            try KleptonPewTrace.checkKeys(decoder,allowed:keys,required:keys)
            let c=try decoder.container(keyedBy:CodingKeys.self)
            schema=try c.decode(Int.self,forKey:.schema);source=try c.decode(String.self,forKey:.source)
            representation=try c.decode(String.self,forKey:.representation)
            valid=try c.decode(UInt32.self,forKey:.valid);tracked=try c.decode(UInt32.self,forKey:.tracked)
            joints=try c.decode([Joint].self,forKey:.joints);sourcePoints=nil
            guard isStructurallyValid else{throw CocoaError(.coderInvalidValue)}
        }
        func encode(to encoder:Encoder)throws {
            guard isStructurallyValid else{throw CocoaError(.coderInvalidValue)}
            var c=encoder.container(keyedBy:CodingKeys.self)
            try c.encode(schema,forKey:.schema);try c.encode(source,forKey:.source)
            try c.encode(representation,forKey:.representation);try c.encode(valid,forKey:.valid)
            try c.encode(tracked,forKey:.tracked);try c.encode(joints,forKey:.joints)
        }
        static func ==(a:Self,b:Self)->Bool {
            a.schema==b.schema && a.source==b.source && a.representation==b.representation &&
                a.valid==b.valid && a.tracked==b.tracked && a.joints==b.joints
        }
        var isStructurallyValid:Bool {
            guard schema==1,source=="unpredicted_validated_joint_frame",representation=="world_xyzw_ieee754",
                  valid & ~Self.selectedMask == 0,tracked & ~valid == 0,joints.count<=Self.selectedSlots.count else{return false}
            var last=0,mask:UInt32=0
            for joint in joints {
                guard Self.selectedSlots.contains(joint.joint),joint.joint>last,joint.isFiniteUnit else{return false}
                last=joint.joint;mask |= UInt32(1)<<joint.joint
            }
            return mask==valid
        }
        private static func selectedPoints(_ sample:KleptonHandSample)->[Point?]? {
            guard sample.fingers.count==4 else{return nil}
            return [sample.wrist,sample.fingers[0].base,sample.fingers[0].knuckle,sample.indexMiddle,
                    sample.indexDistal,sample.fingers[0].tip,sample.fingers[1].knuckle,sample.fingers[3].knuckle].map{$0.map(Point.init)}
        }
        private func matches(points:[Point?],sampleTracked:Bool,mask:UInt32?,middle:Point?,distal:Point?)->Bool {
            guard isStructurallyValid,sampleTracked,let mask,points.count==Self.selectedSlots.count,
                  let wrist=points[0],wrist.value.x.isFinite,wrist.value.y.isFinite,wrist.value.z.isFinite,
                  middle==points[3],distal==points[4],tracked==mask & Self.selectedMask else{return false}
            var expected:UInt32=0
            for (slot,point) in zip(Self.selectedSlots,points) {
                if let point,point.value.x.isFinite,point.value.y.isFinite,point.value.z.isFinite {expected |= UInt32(1)<<slot}
            }
            return expected==valid && (sourcePoints.map{$0==points} ?? true)
        }
        func matches(_ sample:KleptonHandSample)->Bool {
            guard let points=Self.selectedPoints(sample) else{return false}
            return matches(points:points,sampleTracked:sample.tracked,mask:sample.trackedJointMask,
                           middle:sample.fingers[0].middle.map(Point.init),distal:sample.fingers[0].distal.map(Point.init))
        }
        fileprivate func matches(_ sample:Sample)->Bool {
            guard sample.fingers.count==4 else{return false}
            return matches(points:[sample.wrist,sample.fingers[0].base,sample.fingers[0].knuckle,sample.indexMiddle,
                                   sample.indexDistal,sample.fingers[0].tip,sample.fingers[1].knuckle,sample.fingers[3].knuckle],
                           sampleTracked:sample.tracked,mask:sample.trackedJointMask,
                           middle:sample.fingers[0].middle,distal:sample.fingers[0].distal)
        }
    }
    struct Sample:Codable,Equatable,Sendable {
        var inputSchema:String
        var tracked:Bool,wrist:Point?,thumb:Point?,thumbBase:Point?,thumbKnuckle:Point?
        var indexMiddle:Point?,indexDistal:Point?,fingers:[Finger],trackedJointMask:UInt32?
        var jointRotations:JointRotations?
        private enum CodingKeys:String,CodingKey {case inputSchema,tracked,wrist,thumb,thumbBase,thumbKnuckle,indexMiddle,indexDistal,fingers,trackedJointMask,jointRotations}
        init(_ s:KleptonHandSample,jointRotations:JointRotations?=nil) {
            inputSchema=KleptonPewTrace.inputSchema
            tracked=s.tracked;wrist=s.wrist.map(Point.init);thumb=s.thumb.map(Point.init)
            thumbBase=s.thumbBase.map(Point.init);thumbKnuckle=s.thumbKnuckle.map(Point.init)
            indexMiddle=s.indexMiddle.map(Point.init);indexDistal=s.indexDistal.map(Point.init)
            fingers=s.fingers.map(Finger.init);trackedJointMask=s.trackedJointMask
            self.jointRotations=jointRotations
        }
        init(from decoder:Decoder)throws {
            let c=try decoder.container(keyedBy:CodingKeys.self)
            inputSchema=try c.decode(String.self,forKey:.inputSchema)
            guard KleptonPewTrace.supportsInputSchema(inputSchema) else {throw CocoaError(.coderInvalidValue)}
            var allowed:Set<String>=["inputSchema","tracked","wrist","thumb","thumbBase","thumbKnuckle","indexMiddle","indexDistal","fingers","trackedJointMask"]
            var required:Set<String>=["inputSchema","tracked","fingers"]
            if inputSchema==KleptonPewTrace.inputSchema {allowed.insert("jointRotations");required.insert("jointRotations")}
            try KleptonPewTrace.checkKeys(decoder,allowed:allowed,required:required)
            tracked=try c.decode(Bool.self,forKey:.tracked);wrist=try c.decodeIfPresent(Point.self,forKey:.wrist)
            thumb=try c.decodeIfPresent(Point.self,forKey:.thumb);thumbBase=try c.decodeIfPresent(Point.self,forKey:.thumbBase)
            thumbKnuckle=try c.decodeIfPresent(Point.self,forKey:.thumbKnuckle)
            indexMiddle=try c.decodeIfPresent(Point.self,forKey:.indexMiddle);indexDistal=try c.decodeIfPresent(Point.self,forKey:.indexDistal)
            fingers=try c.decode([Finger].self,forKey:.fingers);trackedJointMask=try c.decodeIfPresent(UInt32.self,forKey:.trackedJointMask)
            jointRotations=try c.decodeIfPresent(JointRotations.self,forKey:.jointRotations)
            guard hasValidSupplementalContext else{throw CocoaError(.coderInvalidValue)}
        }
        var hasValidSupplementalContext:Bool {
            guard KleptonPewTrace.supportsInputSchema(inputSchema) else{return false}
            if inputSchema==KleptonPewTrace.legacyInputSchema {return jointRotations==nil}
            return jointRotations.map{$0.matches(self)} ?? true
        }
        func encode(to encoder:Encoder)throws {
            guard hasValidSupplementalContext else{throw CocoaError(.coderInvalidValue)}
            var c=encoder.container(keyedBy:CodingKeys.self)
            try c.encode(inputSchema,forKey:.inputSchema);try c.encode(tracked,forKey:.tracked)
            try c.encodeIfPresent(wrist,forKey:.wrist);try c.encodeIfPresent(thumb,forKey:.thumb)
            try c.encodeIfPresent(thumbBase,forKey:.thumbBase);try c.encodeIfPresent(thumbKnuckle,forKey:.thumbKnuckle)
            try c.encodeIfPresent(indexMiddle,forKey:.indexMiddle);try c.encodeIfPresent(indexDistal,forKey:.indexDistal)
            try c.encode(fingers,forKey:.fingers);try c.encodeIfPresent(trackedJointMask,forKey:.trackedJointMask)
            if inputSchema==KleptonPewTrace.inputSchema {
                if let jointRotations {try c.encode(jointRotations,forKey:.jointRotations)}
                else {try c.encodeNil(forKey:.jointRotations)}
            }
        }
        func value()throws->KleptonHandSample {
            // Preserve bounded malformed inputs for refusal replay. Missing
            // support observations stay nil and never come from legacy data.
            guard hasValidSupplementalContext,fingers.count<=16 else {throw CocoaError(.coderInvalidValue)}
            var s=KleptonHandSample();s.tracked=tracked;s.wrist=wrist?.value;s.thumb=thumb?.value
            s.thumbBase=thumbBase?.value;s.thumbKnuckle=thumbKnuckle?.value
            s.indexMiddle=indexMiddle?.value;s.indexDistal=indexDistal?.value
            s.fingers=fingers.map{$0.value};s.trackedJointMask=trackedJointMask;return s
        }
    }
    struct Update:Codable,Equatable,Sendable {
        var sample:Sample,side:Int,scale:Word32,observedAt:Word64,now:Word64,context:Word64
        var expectedOutput:KleptonPewPew.TraceOutput
    }
    struct Reset:Codable,Equatable,Sendable {
        var time:Word64,reason:String
    }
    enum ResetReason:String,Codable,Sendable {
        case inputTrackingRevision="input_tracking_revision",weaponRoleChanged="weapon_role_changed"
        case teleportOwnership="teleport_ownership",roomBlocked="room_blocked"
        case fireDeliveryCancellation="fire_delivery_cancellation",opticalPoseUnavailable="optical_pose_unavailable"
        case external="external"
    }
    struct Operation:Codable,Equatable,Sendable {
        enum Kind:String,Codable,Sendable {case update,reset}
        var sequence:UInt64,hand:Int,kind:Kind
        var update:Update?,reset:Reset?,after:KleptonPewPew.TraceState
        var hasBoundedCaptureShape:Bool {
            guard sequence>0,(0...1).contains(hand),after.version==KleptonPewPew.traceStateVersion else{return false}
            switch kind {
            case .update:return reset==nil && update.map{$0.sample.hasValidSupplementalContext && $0.sample.fingers.count<=4} == true
            case .reset:return update==nil && reset.map{!$0.reason.isEmpty && $0.reason.utf8.count<=64} == true
            }
        }
        static func update(sequence:UInt64,hand:Int,sample:KleptonHandSample,side:Int,scale:Float,
                           observedAt:Double,now:Double,context:UInt64,output:KleptonPewPew.Output,
                           after:KleptonPewPew.TraceState,jointRotations:JointRotations?=nil)->Self {
            .init(sequence:sequence,hand:hand,kind:.update,
                  update:.init(sample:Sample(sample,jointRotations:jointRotations),side:side,scale:Word32(scale),observedAt:Word64(observedAt),
                      now:Word64(now),context:Word64(bits:context),expectedOutput:.init(output)),reset:nil,after:after)
        }
        static func reset(sequence:UInt64,hand:Int,time:Double,reason:String,after:KleptonPewPew.TraceState)->Self {
            .init(sequence:sequence,hand:hand,kind:.reset,update:nil,reset:.init(time:Word64(time),reason:reason),after:after)
        }
    }
    struct Gap:Codable,Equatable,Sendable {
        var firstSequence:UInt64,lastSequence:UInt64,reason:String
    }
    struct Footer:Codable,Equatable,Sendable {
        var lastSequence:UInt64,operationCount:UInt64,droppedOperations:UInt64,complete:Bool,reason:String
    }
    enum Record:Codable,Equatable,Sendable {
        case header(Header),operation(Operation),gap(Gap),footer(Footer)
        private enum Keys:String,CodingKey {case schema,kind,value,sha256}
        private enum Kind:String,Codable {case header,operation,gap,footer}
        // Payload bytes are checksummed and base64-wrapped by Codable. Hex
        // scalar fields inside them preserve every bit. This is accidental
        // corruption detection, not authentication of who produced a trace.
        func encode(to encoder:Encoder)throws {
            let e=JSONEncoder();e.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
            let kind:Kind,data:Data
            switch self {
            case .header(let v):kind = .header;data=try e.encode(v)
            case .operation(let v):kind = .operation;data=try e.encode(v)
            case .gap(let v):kind = .gap;data=try e.encode(v)
            case .footer(let v):kind = .footer;data=try e.encode(v)
            }
            guard data.count<=32768 else {throw CocoaError(.coderInvalidValue)}
            var c=encoder.container(keyedBy:Keys.self)
            try c.encode(KleptonPewTrace.wireSchema,forKey:.schema);try c.encode(kind,forKey:.kind)
            try c.encode(data,forKey:.value);try c.encode(KleptonPewTrace.sha256(data),forKey:.sha256)
        }
        init(from decoder:Decoder)throws {
            try KleptonPewTrace.checkKeys(decoder,allowed:["schema","kind","value","sha256"],required:["schema","kind","value","sha256"])
            let c=try decoder.container(keyedBy:Keys.self)
            guard try c.decode(Int.self,forKey:.schema)==KleptonPewTrace.wireSchema else {throw CocoaError(.coderInvalidValue)}
            let data=try c.decode(Data.self,forKey:.value),digest=try c.decode(String.self,forKey:.sha256)
            guard data.count<=32768,KleptonPewTrace.sha256(data)==digest else {throw CocoaError(.coderInvalidValue)}
            let d=JSONDecoder()
            switch try c.decode(Kind.self,forKey:.kind) {
            case .header:self = .header(try d.decode(Header.self,from:data))
            case .operation:self = .operation(try d.decode(Operation.self,from:data))
            case .gap:self = .gap(try d.decode(Gap.self,from:data))
            case .footer:self = .footer(try d.decode(Footer.self,from:data))
            }
        }
    }
    struct ReplayResult:Codable,Equatable {
        var complete=false,parity=false,operations=0,outputMismatches=0,stateMismatches=0
        var declaredOrigin:Origin?
        var mismatchSequences=[UInt64](),problems=[String]()
        var boundary="Production Pew decisions only; not published transport, Alyx consumption or Apple prediction replay."
    }
    static func sha256(_ data:Data)->String {SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}
    static func replay(_ records:[Record],expectedIdentity:Identity)->ReplayResult {
        var result=ReplayResult(),models=[KleptonPewPew](),headerSeen=false,footerSeen=false,next:UInt64=1
        var recordedInputSchema:String?
        func problem(_ reason:String) {if result.problems.count<32 && !result.problems.contains(reason) {result.problems.append(reason)}}
        for record in records {
            if footerSeen {problem("records_after_footer");continue}
            switch record {
            case .header(let header):
                guard !headerSeen else {problem("duplicate_header");continue}
                headerSeen=true
                result.declaredOrigin=header.origin
                guard header.identity.valid,expectedIdentity.valid,header.identity.matchesRecognizer(expectedIdentity) else {problem("source_or_settings_identity_mismatch");continue}
                guard KleptonPewTrace.supportsInputSchema(header.inputSchema),header.boundary=="pew_update_reset_only",header.clockDomain=="CACurrentMediaTime_original_ieee754_bits",
                      header.initialStates.count==2 else {problem("invalid_header");continue}
                recordedInputSchema=header.inputSchema
                do {models=try header.initialStates.map{try KleptonPewPew(replaying:$0)}}
                catch {problem("invalid_initial_state")}
            case .operation(let operation):
                guard models.count==2 else {problem("operation_without_valid_header");continue}
                guard operation.sequence==next,next<UInt64.max else {problem("missing_duplicate_or_out_of_order_operation");continue}
                next+=1
                guard (0...1).contains(operation.hand) else {problem("invalid_hand");continue}
                let hand=operation.hand
                do {
                    let outputMismatch:Bool
                    switch operation.kind {
                    case .update:
                        guard let u=operation.update,operation.reset==nil,u.sample.inputSchema==recordedInputSchema else {throw CocoaError(.coderInvalidValue)}
                        _=try u.expectedOutput.value()
                        let output=models[hand].update(try u.sample.value(),side:u.side,scale:u.scale.floatValue,
                            observedAt:u.observedAt.doubleValue,now:u.now.doubleValue,context:u.context.bits)
                        outputMismatch=KleptonPewPew.TraceOutput(output) != u.expectedOutput
                    case .reset:
                        guard let r=operation.reset,operation.update==nil,!r.reason.isEmpty,r.reason.utf8.count<=64 else {throw CocoaError(.coderInvalidValue)}
                        models[hand].reset(at:r.time.doubleValue);outputMismatch=false
                    }
                    // Expected snapshots validate continuity; they are NEVER
                    // installed after an operation to hide a prior divergence.
                    let stateMismatch=models[hand].traceState() != operation.after
                    result.operations+=1
                    if outputMismatch {result.outputMismatches+=1}
                    if stateMismatch {result.stateMismatches+=1}
                    if (outputMismatch || stateMismatch) && result.mismatchSequences.count<32 {result.mismatchSequences.append(operation.sequence)}
                } catch {problem("invalid_operation")}
            case .gap:
                problem("recording_gap")
            case .footer(let footer):
                footerSeen=true
                if !footer.complete || footer.droppedOperations != 0 {problem("capture_incomplete")}
                if footer.operationCount != UInt64(result.operations) || footer.lastSequence != next-1 {problem("footer_count_mismatch")}
            }
        }
        if !headerSeen {problem("missing_header")}
        if !footerSeen {problem("missing_footer")}
        if result.operations==0 {problem("empty_trace")}
        result.complete=result.problems.isEmpty
        result.parity=result.complete && result.outputMismatches==0 && result.stateMismatches==0
        return result
    }
    static func decodeJSONLines(_ data:Data)throws->[Record] {
        guard data.count<=64*1024*1024,!data.isEmpty,data.last==10,
              let text=String(data:data,encoding:.utf8) else {throw CocoaError(.coderReadCorrupt)}
        let lines=text.split(separator:"\n",omittingEmptySubsequences:false)
        guard lines.count<=30002 else {throw CocoaError(.coderReadCorrupt)}
        let decoder=JSONDecoder()
        var inputSchema:String?
        return try lines.dropLast().map {line in
            guard !line.isEmpty,line.utf8.count<=65536 else {throw CocoaError(.coderReadCorrupt)}
            let record=try decoder.decode(Record.self,from:Data(line.utf8))
            if case .header(let header)=record {
                guard inputSchema==nil else{throw CocoaError(.coderInvalidValue)}
                inputSchema=header.inputSchema
            }
            if case .operation(let operation)=record,let update=operation.update {
                guard update.sample.inputSchema==inputSchema else{throw CocoaError(.coderInvalidValue)}
            }
            return record
        }
    }
    static func replayFile(_ url:URL,expectedIdentity:Identity)->ReplayResult {
        do {
            let attributes=try FileManager.default.attributesOfItem(atPath:url.path)
            guard let size=attributes[.size] as? NSNumber,size.uint64Value<=64*1024*1024 else {throw CocoaError(.coderReadCorrupt)}
            var result=replay(try decodeJSONLines(Data(contentsOf:url)),expectedIdentity:expectedIdentity)
            // A footer can have reached disk before a final flush/close failed.
            // The writer only renames after successful finalization.
            if url.pathExtension=="partial" || url.lastPathComponent.hasSuffix(".incomplete.jsonl") {
                result.complete=false;result.parity=false;result.problems.append("capture_not_finalized")
            }
            return result
        } catch {
            var result=ReplayResult();result.problems=["trace_decode_or_integrity_failure"];return result
        }
    }
}
