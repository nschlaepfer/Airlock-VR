import Foundation

// Passive summaries of final renderer/input publications, not distinct ARKit
// observations, player intent, catches or game outcomes. No joints, positions,
// object identifiers or room information enter the wire format. Call once per
// final hand packet; gripHeld must use the existing packet's own grip threshold.
struct KleptonGripDiagnostics {
    private var began:Double?,last:Double?,hand:Int?,previousHeld:Bool?
    private var sequence:UInt64=0
    private var samples=0,capped=false
    // Fixed append-only schema1 ordering, independent of other enum layouts.
    private var states=[Int](repeating:0,count:2) // held, open
    private var edges=[Int](repeating:0,count:2) // press, release
    // noObservation, untracked, noPose, invalidAge, staleAge,
    // noMiddle, noRing, noLittle, blocked. Nonexclusive sample indicators.
    private var quality=[Int](repeating:0,count:9)
    // withBlock, withLoss, withNeither. First two may both count one release;
    // withNeither is unattributed and does not mean the release was deliberate.
    private var releases=[Int](repeating:0,count:3)
    private var gaps=0,maxGapMs=0,maxAgeMs=0

    private mutating func clear(at time:Double?,hand:Int?,resetEdges:Bool) {
        began=time;last=time;self.hand=hand;samples=0;capped=false
        for i in states.indices {states[i]=0}
        for i in edges.indices {edges[i]=0}
        for i in quality.indices {quality[i]=0}
        for i in releases.indices {releases[i]=0}
        gaps=0;maxGapMs=0;maxAgeMs=0
        if resetEdges {previousHeld=nil}
    }

    mutating func observe(at now:Double,hand:Int,gripHeld:Bool,
                          observationPresent:Bool,sampleTracked:Bool,hasValidPose:Bool,
                          observationAge:Double?,middleAvailable:Bool,ringAvailable:Bool,
                          littleAvailable:Bool,blocked:Bool)->String? {
        guard now.isFinite,(0...1).contains(hand) else {
            clear(at:nil,hand:nil,resetEdges:true);return nil
        }
        if began==nil || self.hand != hand || last.map({now<$0}) == true {
            clear(at:now,hand:hand,resetEdges:true)
        }
        let gap=last.map{now-$0} ?? 0;last=now
        // These are the publication path's existing freshness limits, not new
        // control thresholds. Invalid age and stale age remain separate bins.
        let finiteAge=observationAge.flatMap{$0.isFinite ? $0:nil}
        let invalidAge=observationPresent && (finiteAge==nil || finiteAge! < -0.02)
        let staleAge=observationPresent && finiteAge.map{$0>0.1} == true
        let loss = !observationPresent || !sampleTracked || !hasValidPose || invalidAge || staleAge
        if samples<1_000_000 {
            samples+=1;states[gripHeld ? 0:1]+=1
            if !observationPresent {quality[0]+=1}
            if !sampleTracked {quality[1]+=1}
            if !hasValidPose {quality[2]+=1}
            if invalidAge {quality[3]+=1}
            if staleAge {quality[4]+=1}
            if !middleAvailable {quality[5]+=1}
            if !ringAvailable {quality[6]+=1}
            if !littleAvailable {quality[7]+=1}
            if blocked {quality[8]+=1}
            // Establishing the initial state or recovering the logger's clock
            // must not manufacture an input edge. Window rotation preserves it.
            if let previousHeld,previousHeld != gripHeld {
                edges[gripHeld ? 0:1]+=1
                if !gripHeld {
                    if blocked {releases[0]+=1}
                    if loss {releases[1]+=1}
                    if !blocked && !loss {releases[2]+=1}
                }
            }
            if gap>0.15 {gaps+=1}
        } else {capped=true}
        previousHeld=gripHeld
        // Clamp before integer conversion even when a finite subtraction or
        // multiplication overflows to infinity. No unbounded timing precision.
        maxGapMs=max(maxGapMs,Int(min(10_000,max(0,gap*1000))))
        if let age=finiteAge {maxAgeMs=max(maxAgeMs,Int(min(10_000,max(0,age*1000))))}
        guard now-began!>=5,sequence<UInt64.max else{return nil}
        sequence+=1
        let line="schema=1 hand=\(hand) window=\(sequence) samples=\(samples) states=\(states.map(String.init).joined(separator:",")) edges=\(edges.map(String.init).joined(separator:",")) quality=\(quality.map(String.init).joined(separator:",")) releases=\(releases.map(String.init).joined(separator:",")) gaps=\(gaps) gap_ms=\(maxGapMs) age_ms=\(maxAgeMs) capped=\(capped ? 1:0)"
        clear(at:now,hand:hand,resetEdges:false)
        return line
    }
}
