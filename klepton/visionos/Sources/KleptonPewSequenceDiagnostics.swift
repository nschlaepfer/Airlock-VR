import Foundation

// Passive, position-free observations of the existing recognizer. A sequence
// begins only after its armed-neutral output on the configured weapon hand.
// Neither the role nor an interrupted sequence proves equipment or user intent.
struct KleptonPewSequenceDiagnostics {
    // Passive confidence from exactly the sample already consumed. The bits
    // retain the existing log format: 1=index/palm, 2=thumb, 4=support; groups
    // overlap at middle/little MCP (slots 12/22). Finite inferred points are
    // evidence of availability, not proof that an estimate is accurate.
    // A legacy mask or incomplete geometry cannot establish these categories.
    static func inferredJointGroups(for sample:KleptonHandSample)->UInt8? {
        guard sample.tracked,sample.fingers.count==4,let mask=sample.trackedJointMask else{return nil}
        var inferred:UInt8=0
        func include(_ point:SIMD3<Float>?,slot:Int,group:UInt8)->Bool {
            guard let point,point.x.isFinite,point.y.isFinite,point.z.isFinite else{return false}
            if mask & (UInt32(1)<<slot)==0 {inferred |= group}
            return true
        }
        // Same anatomical indices as KleptonHandSample.init(joints:). Use the
        // canonical index PIP/DIP fields that the recognizer consumes, rather
        // than independently reading ARKit or reconstructing an absent point.
        guard include(sample.wrist,slot:1,group:1),
              include(sample.fingers[0].base,slot:6,group:1),
              include(sample.fingers[0].knuckle,slot:7,group:1),
              include(sample.indexMiddle,slot:8,group:1),
              include(sample.indexDistal,slot:9,group:1),
              include(sample.fingers[0].tip,slot:10,group:1),
              include(sample.fingers[1].knuckle,slot:12,group:1),
              include(sample.fingers[3].knuckle,slot:22,group:1),
              include(sample.thumbBase,slot:2,group:2),
              include(sample.thumbKnuckle,slot:3,group:2),
              include(sample.thumb,slot:5,group:2) else{return nil}
        for finger in 1...3 {
            let f=sample.fingers[finger],slot=6+finger*5
            guard include(f.base,slot:slot,group:4),include(f.knuckle,slot:slot+1,group:4),
                  include(f.middle,slot:slot+2,group:4),include(f.distal,slot:slot+3,group:4),
                  include(f.tip,slot:slot+4,group:4) else{return nil}
        }
        return inferred
    }

    private enum Phase:Int { case ready,closing }
    private enum End:Int { case recognized,returnedWithoutPress,gateInterrupted,contextChanged,roleChanged,clockBreak }
    private static let limit=1_000_000
    private var phase:Phase?,lastNow:Double?,lastObservation:Double?,began:Double?
    private var context:UInt64?,role:Bool?
    private var sequence:UInt64=0
    private var observations=0,duplicates=0,ended=0
    private var ends=[Int](repeating:0,count:6)
    private var readyGates=[Int](repeating:0,count:KleptonPewPew.Gate.allCases.count)
    private var closingGates=[Int](repeating:0,count:KleptonPewPew.Gate.allCases.count)
    private var blockerBends=[Int](repeating:0,count:6)
    // Known, unavailable, then index/palm, thumb and support inferred flags.
    // The final three overlap. Valid-but-inferred does not mean incorrect.
    private var confidence=[Int](repeating:0,count:5)

    private mutating func clearWindow(at time:Double?) {
        began=time;observations=0;duplicates=0;ended=0
        ends = .init(repeating:0,count:6)
        readyGates = .init(repeating:0,count:readyGates.count)
        closingGates = .init(repeating:0,count:closingGates.count)
        blockerBends = .init(repeating:0,count:6)
        confidence = .init(repeating:0,count:5)
    }
    private mutating func resetClock(at time:Double?) {
        phase=nil;lastNow=time;lastObservation=nil;context=nil;role=nil
        clearWindow(at:time)
    }
    private mutating func finish(_ why:End,gate:KleptonPewPew.Gate = .neutral,
                                 band:Int=0,inferredJointGroups:UInt8?=nil) {
        guard let active=phase else{return}
        phase=nil
        guard ended<Self.limit else{return}
        ended+=1;ends[why.rawValue]+=1
        guard why == .gateInterrupted else{return}
        if active == .ready {readyGates[gate.rawValue]+=1}
        else {closingGates[gate.rawValue]+=1}
        blockerBends[(0..<6).contains(band) ? band:0]+=1
        if let quality=inferredJointGroups,quality<=7 {
            confidence[0]+=1
            for i in 0..<3 where quality & (1<<i) != 0 {confidence[i+2]+=1}
        } else {confidence[1]+=1}
    }

    // Caller supplies the same already-consumed observation time and output.
    // Optional confidence is only three coarse flags; nil means unavailable.
    // No new tracker reads, pose data, gesture thresholds or control feedback.
    mutating func observe(_ output:KleptonPewPew.Output,observedAt:Double,now:Double,
                          weaponRole:Bool,context newContext:UInt64,blocked:Bool=false,
                          reserved:Bool=false,inferredJointGroups:UInt8?=nil)->String? {
        guard now.isFinite,observedAt.isFinite else {resetClock(at:nil);return nil}
        if lastNow.map({now<$0}) == true {resetClock(at:now);return nil}
        if began==nil {began=now}
        if let old=context,old != newContext {finish(.contextChanged)}
        if let old=role,old != weaponRole {finish(.roleChanged)}
        context=newContext;role=weaponRole
        if let last=lastNow,now-last>0.15 {finish(.clockBreak);lastObservation=nil}
        lastNow=now
        consume(output,observedAt:observedAt,weaponRole:weaponRole,
                blocked:blocked,reserved:reserved,inferredJointGroups:inferredJointGroups)
        return summary(at:now)
    }
    private mutating func consume(_ output:KleptonPewPew.Output,observedAt:Double,
                                  weaponRole:Bool,blocked:Bool,reserved:Bool,
                                  inferredJointGroups:UInt8?) {
        guard weaponRole else{return}
        // Actual arbitration/tracking loss may happen between observations.
        if blocked || reserved {
            finish(.gateInterrupted,gate:blocked ? .blocked:.reserved,inferredJointGroups:inferredJointGroups)
            lastObservation=observedAt;return
        }
        if output.gate == .tracking || output.gate == .freshness || output.gate == .clock {
            finish(.gateInterrupted,gate:output.gate,band:output.indexBand,inferredJointGroups:inferredJointGroups)
            lastObservation=observedAt;return
        }
        if let last=lastObservation {
            if observedAt<last {resetClock(at:lastNow);return}
            if observedAt==last {if duplicates<Self.limit {duplicates+=1};return}
        }
        lastObservation=observedAt
        if observations<Self.limit {observations+=1}
        // Read the recognizer's actual released-ready state. Absolute angle
        // bands alone miss repeat pulls and a relative opening reference.
        if output.gate == .ready && !output.closing && !output.pressed {
            if phase == .closing {finish(.returnedWithoutPress)}
            phase = .ready;return
        }
        guard phase != nil else{return}
        if output.pressed {finish(.recognized);return}
        if output.gate == .ready || output.gate == .dwell {
            if output.closing || output.indexBand>=4 {phase = .closing}
            else if phase == .closing && output.indexBand==3 {finish(.returnedWithoutPress)}
            return
        }
        finish(.gateInterrupted,gate:output.gate,band:output.indexBand,inferredJointGroups:inferredJointGroups)
    }
    // Separate for bounded flushing/testing. A backwards or invalid clock
    // discards the partial window as well as the unfinished sequence.
    mutating func summary(at now:Double)->String? {
        guard now.isFinite else {resetClock(at:nil);return nil}
        if lastNow.map({now<$0}) == true {resetClock(at:now);return nil}
        lastNow=now
        guard let began,now-began>=5,sequence<UInt64.max else{return nil}
        sequence+=1
        let line="schema=1 window=\(sequence) observations=\(observations) duplicates=\(duplicates) ends=\(ends.map(String.init).joined(separator:",")) ready_gates=\(readyGates.map(String.init).joined(separator:",")) closing_gates=\(closingGates.map(String.init).joined(separator:",")) blocker_bends=\(blockerBends.map(String.init).joined(separator:",")) confidence=\(confidence.map(String.init).joined(separator:","))"
        clearWindow(at:now)
        return line
    }
}
