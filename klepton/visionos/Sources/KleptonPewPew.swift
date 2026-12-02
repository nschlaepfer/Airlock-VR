import Foundation
import simd

// Gun-only intent. Menu/use pinches keep their own channel and neutral latch.
// Finger proximity follows the ALVR-derived geometry in KleptonHandGestures
// (MIT; licenses/ALVR.txt). Posture and gun-only sequencing are local additions.
struct KleptonPewPew {
    static let traceStateVersion=2
    // Airlock (Build 95): a fast, deliberate curl fires near the press threshold instead of at it. The rate comes from
    // two consecutive complete observations already in the trace state (previous geometry and observation time), so
    // replays reproduce it exactly. Slow squeezes and partial measurements keep the threshold, so this only removes
    // the last stretch of a pull that is clearly already happening ("a delay after I pull", Build 85).
    static let fastPullRate:Float=2.5      // index curl per second (0.40 of the range in 160 ms)
    static let fastPullLead:Float=0.15     // how far below the press threshold it may fire
    static let fastPullMaxStep:Float=0.25  // a bigger jump in one observation is a tracking pop, not a finger
    static let preferenceKey="handPewPewEnabled"
    static var enabled:Bool {UserDefaults.standard.object(forKey:preferenceKey) as? Bool ?? true}
    // Append only: these indices are the fixed, position-free diagnostic wire schema.
    enum Gate:Int,CaseIterable {
        case neutral,tracking,freshness,clock,joints,thumbSegments,thumbBent,thumbPalm,
             thumbContact,indexGeometry,support,thumbApproach,ready,dwell,pressed,blocked,reserved
    }
    struct Output {
        var pressed=false;var closing=false;var posture=false
        var reason:KleptonTriggerDiagnostic = .openToArm
        var gate:Gate = .neutral
        // Diagnostic bins only: unknown=0, negative flexion=1, neutral=2,
        // release=3, closing=4, pulled=5. Never used to grant an action.
        var indexBand=0
        // Airlock: the index curl this update measured (0 straight, 1 full),
        // for the aim hold in KleptonAimPull. Not traced; never grants an action.
        var amount:Float=0
    }
    // Explicit opt-in local replay uses scalar bit patterns, not normalized
    // coordinates or rounded timestamps. Creating these values only copies
    // bits; Codable's string formatting happens on the recorder's IO queue.
    struct TraceWord32:Codable,Equatable,Sendable {
        var bits:UInt32
        init(_ value:Float) {bits=value.bitPattern}
        init(bits:UInt32) {self.bits=bits}
        var floatValue:Float {Float(bitPattern:bits)}
        init(from decoder:Decoder)throws {
            let c=try decoder.singleValueContainer(),s=try c.decode(String.self)
            guard s.utf8.count==8,s.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}),let n=UInt32(s,radix:16) else {throw CocoaError(.coderInvalidValue)}
            bits=n
        }
        func encode(to encoder:Encoder)throws {
            var c=encoder.singleValueContainer();let s=String(bits,radix:16)
            try c.encode(String(repeating:"0",count:8-s.count)+s)
        }
    }
    struct TraceWord64:Codable,Equatable,Sendable {
        var bits:UInt64
        init(_ value:Double) {bits=value.bitPattern}
        init(bits:UInt64) {self.bits=bits}
        var doubleValue:Double {Double(bitPattern:bits)}
        init(from decoder:Decoder)throws {
            let c=try decoder.singleValueContainer(),s=try c.decode(String.self)
            guard s.utf8.count==16,s.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}),let n=UInt64(s,radix:16) else {throw CocoaError(.coderInvalidValue)}
            bits=n
        }
        func encode(to encoder:Encoder)throws {
            var c=encoder.singleValueContainer();let s=String(bits,radix:16)
            try c.encode(String(repeating:"0",count:16-s.count)+s)
        }
    }
    struct TraceOutput:Codable,Equatable,Sendable {
        var pressed:Bool,closing:Bool,posture:Bool
        var reason:String,gate:Int,indexBand:Int
        init(_ value:Output) {
            pressed=value.pressed;closing=value.closing;posture=value.posture
            reason=value.reason.rawValue;gate=value.gate.rawValue;indexBand=value.indexBand
        }
        func value()throws->Output {
            guard let reason=KleptonTriggerDiagnostic(rawValue:reason),let gate=Gate(rawValue:gate),
                  (0..<6).contains(indexBand) else {throw CocoaError(.coderInvalidValue)}
            return .init(pressed:pressed,closing:closing,posture:posture,reason:reason,gate:gate,indexBand:indexBand)
        }
    }
    struct TraceGeometry:Codable,Equatable,Sendable {
        var amount:TraceWord32,negative:Bool,partial:Bool
        var proxy:TraceWord32?,partialObserved:Bool
    }
    struct TraceState:Codable,Equatable,Sendable {
        var version=KleptonPewPew.traceStateVersion
        var lastTime:TraceWord64?,lastObservation:TraceWord64?,neutralSince:TraceWord64?,pressSince:TraceWord64?,cutoff:TraceWord64?
        var context:TraceWord64?,side:Int?,neutralThumbReach:TraceWord32?
        var armed:Bool,partialQualified:Bool,previousGeometry:TraceGeometry?,output:TraceOutput
        var relativeRearm:KleptonPewRearm.State
    }
    // Capture is read-only. Restoring is a separate constructor for the offline
    // replayer's initial state only; live gameplay never installs trace state.
    func traceState()->TraceState {
        .init(lastTime:lastTime.map{TraceWord64($0)},lastObservation:lastObservation.map{TraceWord64($0)},
              neutralSince:neutralSince.map{TraceWord64($0)},pressSince:pressSince.map{TraceWord64($0)},cutoff:cutoff.map{TraceWord64($0)},
              context:context.map{TraceWord64(bits:$0)},side:side,neutralThumbReach:neutralThumbReach.map{TraceWord32($0)},
              armed:armed,partialQualified:partialQualified,
              previousGeometry:previousGeometry.map{.init(amount:TraceWord32($0.amount),negative:$0.negative,
                  partial:$0.partial,proxy:$0.proxy.map{TraceWord32($0)},partialObserved:$0.partialObserved)},output:TraceOutput(output),
              relativeRearm:relativeRearm.state)
    }
    init() {}
    init(replaying s:TraceState)throws {
        guard s.version==Self.traceStateVersion,relativeRearm.restore(s.relativeRearm) else {throw CocoaError(.coderInvalidValue)}
        guard !relativeRearm.isActive || s.armed,
              !s.armed || relativeRearm.isActive || relativeRearm.state.peak==nil else {throw CocoaError(.coderInvalidValue)}
        lastTime=s.lastTime?.doubleValue;lastObservation=s.lastObservation?.doubleValue
        neutralSince=s.neutralSince?.doubleValue;pressSince=s.pressSince?.doubleValue;cutoff=s.cutoff?.doubleValue
        context=s.context?.bits;side=s.side;neutralThumbReach=s.neutralThumbReach?.floatValue
        armed=s.armed;partialQualified=s.partialQualified
        previousGeometry=s.previousGeometry.map{.init(amount:$0.amount.floatValue,negative:$0.negative,
            partial:$0.partial,proxy:$0.proxy?.floatValue,partialObserved:$0.partialObserved)}
        output=try s.output.value()
    }
    private var lastTime:Double?,lastObservation:Double?,neutralSince:Double?,pressSince:Double?,cutoff:Double?
    private var context:UInt64?
    private var side:Int?
    private var neutralThumbReach:Float?
    private var armed=false
    private var partialQualified=false
    private var previousGeometry:IndexGeometry?
    private var relativeRearm=KleptonPewRearm()
    private var output=Output()
    mutating func reset(at time:Double) {
        let boundary=[time,lastTime,lastObservation,cutoff].compactMap{$0}.filter{$0.isFinite}.max()
        let current=context,currentSide=side;self = .init();context=current;side=currentSide;cutoff=boundary
    }
    // A measured posture change happened at observation time. Fencing it at
    // render time discards the following legitimate neutral samples whenever
    // tracking arrives late, extending the neutral dwell by the transport lag.
    // External resets and tracking/context failures still use reset(at:) above.
    private mutating func resetObservedPosture(at observation:Double) {
        let current=context,currentSide=side,renderTime=lastTime
        self = .init();context=current;side=currentSide;lastTime=renderTime
        lastObservation=observation;cutoff=observation
    }
    private func finite(_ p:SIMD3<Float>?)->SIMD3<Float>? {
        guard let p,p.x.isFinite,p.y.isFinite,p.z.isFinite else{return nil};return p
    }
    // Project into the anatomical flexion plane so finger spread cannot count
    // as pulling a trigger. Use signed joint bends: backwards extension does
    // not become a positive curl. PIP/DIP flexion works even with a straight MCP,
    // where tip-to-palm distance used to require an unnecessarily deep fist.
    private struct IndexGeometry {
        var amount:Float;var negative:Bool;var partial=false
        var proxy:Float?;var partialObserved:Bool
    }
    // Every input used by the partial index measurement and thumb/support
    // posture must have current tracking confidence. DIP (9) is the only
    // omitted joint. Confidence is not physical ground truth; it never fills
    // a missing point. Legacy publishers without a mask cannot use this route.
    private static let partialRequired:UInt32 = [1,2,3,5,6,7,8,10,11,12,15,16,17,20,21,22,25]
        .reduce(UInt32(0)) {$0 | (UInt32(1)<<$1)}
    private static let rearmQualityMask:UInt32 = [1,6,7,8,9,10,12,22]
        .reduce(UInt32(0)) {$0 | (UInt32(1)<<$1)}
    private func indexCurl(_ hand:KleptonHandSample,side:Int,scale:Float)->IndexGeometry? {
        guard let wrist=finite(hand.wrist),let middle=finite(hand.fingers[1].knuckle),
              let little=finite(hand.fingers[3].knuckle),let base=finite(hand.fingers[0].base),
              let knuckle=finite(hand.fingers[0].knuckle),let pip=finite(hand.indexMiddle),
              let tip=finite(hand.fingers[0].tip) else{return nil}
        let normal=simd_cross((knuckle-wrist)/scale,(little-wrist)/scale)
        guard simd_length(normal)>0.0001,simd_length(middle-wrist)/scale>0.02 else{return nil}
        // In a right-handed coordinate system the wrist/index/little cross
        // product points into the right palm and out of the left palm. Verify
        // this against Valve's reference hands, not a mirrored test fixture.
        let inward=simd_normalize(normal)*(side==0 ? Float(-1):Float(1))
        let hinge=simd_normalize(simd_cross(simd_normalize(middle-wrist),inward))
        func project(_ v:SIMD3<Float>)->SIMD3<Float>? {
            let length=simd_length(v)/scale
            guard length>=0.005,length<=0.10 else{return nil}
            let flat=v-hinge*simd_dot(v,hinge)
            guard simd_length(flat)>=simd_length(v)*0.25 else{return nil}
            return simd_normalize(flat)
        }
        guard let metacarpal=project(knuckle-base),let proximal=project(pip-knuckle) else{return nil}
        func bend(_ a:SIMD3<Float>,_ b:SIMD3<Float>)->Float {
            atan2(simd_dot(simd_cross(a,b),hinge),simd_dot(a,b))
        }
        func amount(_ flexion:Float)->Float {max(0,min(1,flexion/(Float.pi/2)))}
        let observed=hand.trackedJointMask.map{$0 & Self.partialRequired == Self.partialRequired} ?? false
        // PIP and fingertip give an observed direction even when the joint
        // between them is unavailable. It omits the hidden articulation; it
        // does not reconstruct DIP or extrapolate its previous position.
        let proxyFlexion=project(tip-pip).map{max(0,bend(metacarpal,proximal))+bend(proximal,$0)}
        let proxy=proxyFlexion.map(amount)
        if let dip=finite(hand.indexDistal),let intermediate=project(dip-pip),let distal=project(tip-dip) {
            let flexion=max(0,bend(metacarpal,proximal))+bend(proximal,intermediate)+bend(intermediate,distal)
            return .init(amount:amount(flexion),negative:flexion<0,proxy:proxy,partialObserved:observed)
        }
        guard observed,let flexion=proxyFlexion else{return nil}
        return .init(amount:amount(flexion),negative:flexion<0,partial:true,proxy:proxy,partialObserved:true)
    }
    mutating func update(_ hand:KleptonHandSample,side:Int,scale:Float,observedAt:Double,now:Double,context:UInt64)->Output {
        if let previous=self.context,previous != context {reset(at:now)}
        if let previous=self.side,previous != side {reset(at:now)}
        self.context=context;self.side=side
        guard now.isFinite,observedAt.isFinite,now-observedAt >= -0.02,
              now-observedAt<=0.1,hand.tracked,(0...1).contains(side),scale.isFinite,scale>=0.65,scale<=1.5 else {
            reset(at:now);output.reason=hand.tracked ? .staleObservation:.trackingLost
            output.gate=hand.tracked ? .freshness:.tracking;return output
        }
        if let lastTime,now<lastTime || now-lastTime>0.15 {reset(at:now)}
        lastTime=now
        if let cutoff,observedAt<=cutoff {return output}
        if let lastObservation,observedAt==lastObservation {return output}
        if let lastObservation,observedAt<lastObservation {reset(at:now);output.reason = .invalidClock;output.gate = .clock;return output}
        let priorObservation=self.lastObservation
        self.lastObservation=observedAt;cutoff=nil
        guard hand.fingers.count==4,let thumb=finite(hand.thumb),let base=finite(hand.thumbBase),
              let joint=finite(hand.thumbKnuckle),let wrist=finite(hand.wrist),let middle=finite(hand.fingers[1].knuckle) else {
            reset(at:now);output.reason = .missingJoints;output.gate = .joints;return output
        }
        let a=joint-base,b=thumb-joint
        // Same predicates and ordering as the original conjunction. The
        // separate labels identify which check rejected a real attempt.
        let thumbGate:Gate?
        if !(simd_length(a)/scale>0.012 && simd_length(b)/scale>0.012) {thumbGate = .thumbSegments}
        else if !(simd_dot(simd_normalize(a),simd_normalize(b))>0.35) {thumbGate = .thumbBent}
        else if !(simd_distance(thumb,(wrist+middle)*0.5)/scale>0.055) {thumbGate = .thumbPalm}
        else if !hand.fingers.allSatisfy({finger in finite(finger.tip).map{simd_distance(thumb,$0)/scale>0.025} ?? true}) {thumbGate = .thumbContact}
        else {thumbGate=nil}
        func curl(_ finger:KleptonFingerSample)->Float? {
            guard let base=finite(finger.base),let joint=finite(finger.knuckle),let tip=finite(finger.tip) else{return nil}
            return max(0,min(1,(0.07-simd_distance((base+joint)*0.5,tip)/scale)/0.045))
        }
        if let thumbGate {resetObservedPosture(at:observedAt);output.reason = .thumbClearance;output.gate=thumbGate;return output}
        guard let geometry=indexCurl(hand,side:side,scale:scale),let indexKnuckle=finite(hand.fingers[0].knuckle) else {
            reset(at:now);output.reason = .missingJoints;output.gate = .indexGeometry;return output
        }
        // The reduced chain cannot establish startup neutral by itself. It
        // continues a previously observed, complete neutral gun posture only.
        guard !geometry.partial || partialQualified else {
            reset(at:now);output.reason = .missingJoints;output.gate = .indexGeometry;return output
        }
        let index=geometry.amount
        let band=geometry.negative ? 1:index<=0.3 ? 2:index<=0.4 ? 3:index<0.65 ? 4:5
        var supportingFingers=0
        // Hysteresis for an already-established gun posture. Initial neutral
        // acquisition still requires the original support evidence. Once armed,
        // a small relaxation (4.5mm in normalized tip distance) must not erase
        // that intent and force a new straight-finger dwell. Two CURRENT fingers
        // must still qualify; this never fills missing joints or invents a pull.
        // Existing reset paths revoke armed, and therefore this tolerance too.
        let supportThreshold:Float=armed ? 0.35:0.45
        for i in 1...3 {
            // A finger counts once, even if both independent measurements pass.
            if (curl(hand.fingers[i]).map{$0>=supportThreshold} ?? false)
                || KleptonPewSupport.qualifies(hand,side:side,scale:scale,finger:i) {
                supportingFingers+=1
            }
        }
        guard supportingFingers>=2 else {resetObservedPosture(at:observedAt);output.reason = .supportChanged;output.gate = .support;output.indexBand=band;return output}
        let thumbReach=simd_distance(thumb,indexKnuckle)/scale
        // A thumb moving inward while the index bends is a distinguishable
        // pinch approach. Learn reach only in neutral; do not let a closing
        // pinch redefine its own baseline before the tips actually touch.
        if armed,let neutralThumbReach,thumbReach<neutralThumbReach*0.8 {
            resetObservedPosture(at:observedAt);output.reason = .thumbClearance;output.gate = .thumbApproach;output.indexBand=band;return output
        }
        let methodChanged=previousGeometry.map{$0.partial != geometry.partial} ?? false
        if let old=previousGeometry,methodChanged {
            let crossed=old.partialObserved && geometry.partialObserved
                && old.proxy.map{$0<0.65} == true && geometry.proxy.map{$0>=0.65} == true
            let observedDwell=pressSince != nil && old.partialObserved
                && geometry.partialObserved && old.proxy.map{$0>=0.65} == true
                && geometry.proxy.map{$0>=0.65} == true
            let observedRelease=old.partialObserved && geometry.partialObserved
                && old.proxy.map{$0>0.4} == true && geometry.proxy.map{$0<=0.4} == true
            if !output.pressed && index>=0.65 && !crossed && !observedDwell {
                // A stationary confidence/method change is not a new pull.
                armed=false;neutralSince=nil;pressSince=nil;partialQualified=false
            } else if output.pressed && index<=0.4 && !observedRelease {
                // Refuse ambiguous continuation; recovery while still closed
                // must not turn that conservative release into another shot.
                armed=false;neutralSince=nil;pressSince=nil;partialQualified=false
            }
        }
        let prior=previousGeometry
        previousGeometry=geometry
        output.posture=true
        var acquiredRelative=false
        var pressThreshold:Float=0.65,releaseThreshold:Float=0.40
        if !armed || relativeRearm.isActive {
            let wasRelative=relativeRearm.isActive
            let relative=relativeRearm.update(amount:index,observedAt:observedAt,now:now,
                complete:!geometry.partial,eligible:true,
                measurementKey:hand.trackedJointMask.map{$0 & Self.rearmQualityMask},methodChanged:methodChanged)
            if wasRelative && relative.baseline==nil {
                // Losing a relative reference must revoke its admission too:
                // falling back to .65 while still armed could invent a press.
                armed=false;partialQualified=false;neutralSince=nil;pressSince=nil
                output.pressed=false
            }
            if relative.acquired {
                armed=true;partialQualified=false;neutralSince=nil;pressSince=nil
                neutralThumbReach=thumbReach;output.pressed=false;acquiredRelative=true
            }
            if relative.baseline != nil {
                pressThreshold=relative.pressThreshold;releaseThreshold=relative.releaseThreshold
            }
        }
        if !armed {
            if !geometry.partial && index<=0.3 {
                if neutralSince==nil {neutralSince=observedAt;neutralThumbReach=thumbReach}
                armed=observedAt-neutralSince!>=0.03
            } else {neutralSince=nil}
            if armed {relativeRearm.reset()}
        } else if relativeRearm.isActive {
            // A later ordinary neutral observation hands back to the original
            // range only after its original dwell. Until then, retain the
            // explicit relative thresholds through every release and pull.
            if !geometry.partial && index<=0.3 {
                if neutralSince==nil {neutralSince=observedAt}
                if observedAt-neutralSince!>=0.03 {
                    relativeRearm.reset();pressThreshold=0.65;releaseThreshold=0.40
                }
            } else {neutralSince=nil}
        }
        if armed && !geometry.partial && index<=0.3 && geometry.partialObserved,
           geometry.proxy.map({$0<=0.3}) == true {partialQualified=true}
        var fastPull=false
        if let prior,let priorObservation,!geometry.partial,!prior.partial,!methodChanged {
            let dt=Float(observedAt-priorObservation)
            if dt>0.004 && dt<=0.05 {
                let rise=index-prior.amount
                fastPull=rise/dt>=Self.fastPullRate && rise<=Self.fastPullMaxStep
                    && index>=pressThreshold-Self.fastPullLead && index>releaseThreshold+0.05
            }
        }
        if acquiredRelative || index<=releaseThreshold {output.pressed=false;pressSince=nil}
        else if armed && (index>=pressThreshold || fastPull) && !output.pressed {
            if pressSince==nil {pressSince=observedAt}
            output.pressed=observedAt-pressSince!>=0.008
        } else if !output.pressed {pressSince=nil}
        output.closing=armed && index>releaseThreshold
        output.reason=output.pressed ? .pressed:!armed ? .openToArm:pressSince != nil ? .dwell:.ready
        output.gate=output.pressed ? .pressed:!armed ? .neutral:pressSince != nil ? .dwell:.ready
        output.indexBand=band;output.amount=index
        return output
    }
}

// Additive support evidence for clearly folded fingers whose tips remain far
// from the palm. Existing distance-based support is always preserved. This
// helper neither arms the trigger nor reconstructs missing/inferred joints.
private enum KleptonPewSupport {
    static func qualifies(_ hand:KleptonHandSample,side:Int,scale:Float,finger:Int)->Bool {
        guard hand.tracked,(1...3).contains(finger),hand.fingers.count==4,(0...1).contains(side),
              let mask=hand.trackedJointMask,scale.isFinite,scale>0 else{return false}
        let baseSlot=6+finger*5
        let required:UInt32 = (0x1f << baseSlot) | (1<<1) | (1<<7) | (1<<22)
        guard mask & required == required else{return false}
        func finite(_ p:SIMD3<Float>?)->SIMD3<Float>? {
            guard let p,p.x.isFinite,p.y.isFinite,p.z.isFinite else{return nil};return p
        }
        let f=hand.fingers[finger]
        guard let wrist=finite(hand.wrist),let index=finite(hand.fingers[0].knuckle),
              let little=finite(hand.fingers[3].knuckle),let base=finite(f.base),
              let mcp=finite(f.knuckle),let pip=finite(f.middle),let dip=finite(f.distal),let tip=finite(f.tip) else{return false}
        let normal=simd_cross((index-wrist)/scale,(little-wrist)/scale)
        guard simd_length(normal)>0.0001 else{return false}
        let inward=simd_normalize(normal)*(side==0 ? Float(-1):1)
        let metacarpal=(mcp-base)/scale
        guard simd_length(metacarpal)>=0.005,simd_length(metacarpal)<=0.10 else{return false}
        let rawHinge=simd_cross(simd_normalize(metacarpal),inward)
        guard simd_length(rawHinge)>0.25 else{return false}
        let hinge=simd_normalize(rawHinge)
        func project(_ v:SIMD3<Float>)->SIMD3<Float>? {
            let length=simd_length(v)/scale
            guard length>=0.005,length<=0.10 else{return nil}
            let flat=v-hinge*simd_dot(v,hinge)
            guard simd_length(flat)>=simd_length(v)*0.25 else{return nil};return simd_normalize(flat)
        }
        guard let m=project(mcp-base),let a=project(pip-mcp),let b=project(dip-pip),let c=project(tip-dip) else{return false}
        // Projection can flip a lateral segment from +forward to -forward;
        // atan2(+0,-1) then reports pi without any actual palmward flexion.
        // Require raw 3D evidence before using those projected angles.
        let rawM=simd_normalize(mcp-base),rawA=simd_normalize(pip-mcp)
        let rawB=simd_normalize(dip-pip),rawC=simd_normalize(tip-dip)
        func flexionAxis(_ from:SIMD3<Float>,_ to:SIMD3<Float>,allowStraight:Bool)->Bool {
            let axis=simd_cross(from,to),sine=simd_length(axis)
            if sine<=0.0001 {return allowStraight && simd_dot(from,to)>0}
            // The observed bend axis must point mainly along inward flexion,
            // rather than lateral spread, backward bending or a near reversal.
            return simd_dot(axis/sine,hinge)>=0.5
        }
        guard simd_dot(rawM,rawA)>=0,simd_dot(rawB,inward)>=0.25,
              flexionAxis(rawA,rawB,allowStraight:false),
              flexionAxis(rawB,rawC,allowStraight:true) else{return false}
        func angle(_ x:SIMD3<Float>,_ y:SIMD3<Float>)->Float {atan2(simd_dot(simd_cross(x,y),hinge),simd_dot(x,y))}
        let mcpAngle=angle(m,a),pipAngle=angle(a,b),dipAngle=angle(b,c)
        // A strongly flexed support chain: inward MCP, >=45deg PIP and
        // >=90deg combined IP flexion. Trigger/release thresholds are separate.
        // Straight MCP/DIP are not flexion evidence. Permit only floating-point
        // roundoff there; the raw PIP axis and palmward segment still must pass.
        let roundoff:Float=0.0001
        return mcpAngle >= -roundoff && pipAngle>=Float.pi/4 && dipAngle >= -roundoff && pipAngle+dipAngle>=Float.pi/2
    }
}

#if KL_PEW_SUPPORT_TESTING
// Host-only access to the actual pure helper for projection/sign degeneracy
// tests. No test entry point is included in a normal app build.
func klPewSupportQualifiesForTesting(_ hand:KleptonHandSample,side:Int,scale:Float,finger:Int)->Bool {
    KleptonPewSupport.qualifies(hand,side:side,scale:scale,finger:finger)
}
#endif
