import Foundation

// Passive fixed-size counters only. No joint positions, room geometry or
// landing targets. A renderer observation is not a distinct tracking sample.
struct KleptonTeleportDiagnostics {
    private var began:Double?,last:Double?,hand:Int?
    private var sequence:UInt64=0,samples=0
    // disabled, neutral, ready, holding, aiming
    private var phases=[Int](repeating:0,count:5)
    // began, committed, cancelled (local decisions, not game arrival)
    private var events=[Int](repeating:0,count:3)
    private var reasons=[Int](repeating:0,count:12)
    private var roomBlocked=0,postureBlocked=0,renderGaps=0,maxGapMs=0,maxAgeMs=0
    private mutating func clear(at time:Double?,hand:Int?) {
        began=time;last=time;self.hand=hand;samples=0
        phases = .init(repeating:0,count:5);events = .init(repeating:0,count:3)
        reasons = .init(repeating:0,count:12)
        roomBlocked=0;postureBlocked=0;renderGaps=0;maxGapMs=0;maxAgeMs=0
    }
    // Explicit append-only wire ordering, independent of enum declaration order.
    private func reasonIndex(_ reason:KleptonTeleportIntent.Cancellation?)->Int {
        switch reason {
        case nil:return 0
        case .trackingLost:return 1
        case .staleObservation:return 2
        case .invalidClock:return 3
        case .contextChanged:return 4
        case .gestureUnavailable:return 5
        case .gestureInterrupted:return 6
        case .competingInteraction:return 7
        case .explicitCancel:return 8
        case .shortAim:return 9
        case .invalidTarget:return 10
        case .engineInterrupted:return 11
        }
    }
    mutating func observe(_ output:KleptonTeleportIntent.Output?,at now:Double,hand:Int,
                          enabled:Bool,roomAllows:Bool,gestureAvailable:Bool,observationAge:Double?)->String? {
        guard now.isFinite,(0...1).contains(hand) else {clear(at:nil,hand:nil);return nil}
        if began==nil || self.hand != hand || last.map({now<$0}) == true {clear(at:now,hand:hand)}
        let gap=last.map{now-$0} ?? 0;last=now
        if samples<1_000_000 {
            samples+=1
            let phase:Int
            if !enabled {phase=0}
            else if output?.aiming==true {phase=4}
            else {switch output?.phase {case .ready:phase=2;case .holding:phase=3;default:phase=1}}
            phases[phase]+=1;reasons[reasonIndex(output?.cancellation)]+=1
            if output?.event == .began {events[0]+=1}
            if output?.event == .committed {events[1]+=1}
            if output?.event == .cancelled {events[2]+=1}
            if enabled && !roomAllows {roomBlocked+=1}
            if enabled && !gestureAvailable {postureBlocked+=1}
            if gap>0.15 {renderGaps+=1}
            maxGapMs=max(maxGapMs,Int(min(10_000,max(0,gap*1000))))
            if let age=observationAge,age.isFinite {maxAgeMs=max(maxAgeMs,Int(min(10_000,max(0,age*1000))))}
        }
        guard now-began!>=5,sequence<UInt64.max else{return nil}
        sequence+=1
        let line="schema=1 hand=\(hand) window=\(sequence) samples=\(samples) phases=\(phases.map(String.init).joined(separator:",")) events=\(events.map(String.init).joined(separator:",")) reasons=\(reasons.map(String.init).joined(separator:",")) room=\(roomBlocked) posture=\(postureBlocked) gaps=\(renderGaps) gap_ms=\(maxGapMs) age_ms=\(maxAgeMs)"
        clear(at:now,hand:hand);return line
    }
}

// These values explain the actual readiness conjunction. They never grant
// travel, and contain no joint, room-coordinate or account data.
struct KleptonTeleportAvailability:Equatable {
    let preference,roomMode,roomConfigured,separatePose:Bool
    let gameMode:Int
    var enabled:Bool {preference && roomMode && roomConfigured && separatePose && (gameMode==1 || gameMode==2)}
    var diagnostic:String {
        "schema=1 preference=\(preference ? 1:0) room_mode=\(roomMode ? 1:0) room_configured=\(roomConfigured ? 1:0) bridge=\(separatePose ? 1:0) game_mode=\(gameMode) enabled=\(enabled ? 1:0)"
    }
}
