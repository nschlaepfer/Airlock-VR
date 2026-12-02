import Foundation

// Causal, complete-measurement evidence for a deliberately opening index.
// These normalized-angle/time bounds are engineering starting points, not a
// personal calibration. This helper emits no Fire value and predicts no pose.
struct KleptonPewRearm {
    typealias Word32=KleptonPewPew.TraceWord32
    typealias Word64=KleptonPewPew.TraceWord64
    struct State:Codable,Equatable,Sendable {
        var previousNow:Word64?
        var previousObservation:Word64?
        var cutoff:Word64?
        var previousAmount:Word32?
        var peak:Word32?
        var peakTime:Word64?
        var evidence:Word32?
        var decreasingSteps:UInt8=0
        var baseline:Word32?
        var baselineFrozen=false
        var measurementKey:UInt32?
    }
    struct Output:Equatable,Sendable {
        var acquired:Bool
        var baseline:Float?
        var pressThreshold:Float
        var releaseThreshold:Float
    }
    private(set) var state=State()
    var isActive:Bool {state.baseline != nil}
    private func output(acquired:Bool=false)->Output {
        let baseline=state.baseline?.floatValue
        return .init(acquired:acquired,baseline:baseline,
            pressThreshold:max(0.65,(baseline ?? 0)+0.20),
            releaseThreshold:max(0.40,(baseline ?? 0)+0.05))
    }
    private mutating func clearCandidate() {
        state.peak=nil;state.peakTime=nil;state.evidence=nil;state.decreasingSteps=0
    }
    private mutating func seed(_ amount:Float,at observedAt:Double) {
        state.peak=Word32(amount);state.peakTime=Word64(observedAt)
        state.evidence=Word32(amount);state.decreasingSteps=0
    }
    mutating func reset(at time:Double?=nil) {
        let cutoff=[time,state.cutoff?.doubleValue,state.previousNow?.doubleValue,state.previousObservation?.doubleValue]
            .compactMap{$0}.filter{$0.isFinite && $0>=0}.max()
        state=State();state.cutoff=cutoff.map(Word64.init)
    }
    // Root trace serialization embeds these scalar bit-preserving values. A
    // malformed state cannot install a baseline or bypass a reset barrier.
    @discardableResult mutating func restore(_ saved:State)->Bool {
        func amount(_ value:Word32?)->Bool {value.map{$0.floatValue.isFinite && (0...1).contains($0.floatValue)} ?? true}
        func time(_ value:Word64?)->Bool {value.map{$0.doubleValue.isFinite && $0.doubleValue>=0} ?? true}
        var valid=[saved.previousAmount,saved.peak,saved.evidence,saved.baseline].allSatisfy(amount)
            && [saved.previousNow,saved.previousObservation,saved.cutoff,saved.peakTime].allSatisfy(time)
            && saved.decreasingSteps<=2
        let hasCursor=saved.previousNow != nil && saved.previousObservation != nil && saved.previousAmount != nil
        valid = valid && (hasCursor || (saved.previousNow==nil && saved.previousObservation==nil && saved.previousAmount==nil))
        if let now=saved.previousNow?.doubleValue,let observed=saved.previousObservation?.doubleValue {
            valid = valid && now-observed>=(-0.02) && now-observed<=0.1
        }
        if saved.cutoff != nil {valid = valid && !hasCursor && saved.baseline==nil && saved.peak==nil}
        let hasCandidate=saved.peak != nil && saved.peakTime != nil && saved.evidence != nil
        valid = valid && (hasCandidate || (saved.peak==nil && saved.peakTime==nil && saved.evidence==nil && saved.decreasingSteps==0))
        if hasCandidate {
            valid = valid && hasCursor && saved.baseline==nil && saved.measurementKey != nil
                && saved.peakTime!.doubleValue<=saved.previousObservation!.doubleValue
                && saved.evidence!.floatValue<=saved.peak!.floatValue
                && saved.previousAmount!.floatValue<=saved.peak!.floatValue
            if saved.decreasingSteps>0 {valid = valid && saved.peak!.floatValue-saved.evidence!.floatValue>=0.02}
        }
        if let baseline=saved.baseline?.floatValue {valid = valid && hasCursor && !hasCandidate && baseline<=0.70}
        else if saved.baselineFrozen {valid=false}
        guard valid else {state=State();return false}
        state=saved;return true
    }
    // Feed every consumed observation, including partial/ineligible ones, or
    // reset explicitly. A skipped invalid frame cannot be inferred from angles.
    // A key identifies the same index/palm confidence grouping, not geometry.
    mutating func update(amount:Float,observedAt:Double,now:Double,
                         complete:Bool,eligible:Bool,measurementKey:UInt32?,
                         methodChanged:Bool=false)->Output {
        guard amount.isFinite,(0...1).contains(amount),observedAt.isFinite,now.isFinite,
              observedAt>=0,now>=0,now-observedAt>=(-0.02),now-observedAt<=0.1,
              complete,eligible,!methodChanged else {reset(at:now);return output()}
        if let previous=state.previousNow?.doubleValue,now<previous || now-previous>0.15 {
            reset(at:now);return output()
        }
        if let previous=state.previousObservation?.doubleValue,observedAt<previous {
            reset(at:now);return output()
        }
        if let cutoff=state.cutoff?.doubleValue {
            guard observedAt>cutoff else{return output()}
            state.cutoff=nil
        }
        state.previousNow=Word64(now)
        if state.previousObservation?.doubleValue==observedAt {return output()}
        let previousAmount=state.previousAmount?.floatValue
        state.previousObservation=Word64(observedAt);state.previousAmount=Word32(amount)
        let changedKey=state.measurementKey != measurementKey
        state.measurementKey=measurementKey
        if let baseline=state.baseline?.floatValue {
            // A confidence transition freezes this range until the caller's
            // ordinary absolute-neutral handback or reset. Merely observing a
            // second timestamp at the corrected position is NOT new opening.
            if changedKey {state.baselineFrozen=true}
            if !state.baselineFrozen,measurementKey != nil,let previousAmount,
               amount<previousAmount,amount<baseline {state.baseline=Word32(amount)}
            return output()
        }
        guard measurementKey != nil else {clearCandidate();return output()}
        // Keep original absolute-neutral acquisition/dwell exactly separate.
        guard amount>0.30 else {clearCandidate();return output()}
        guard !changedKey,let peak=state.peak?.floatValue,let peakTime=state.peakTime?.doubleValue,
              let evidence=state.evidence?.floatValue,let previousAmount else {
            seed(amount,at:observedAt);return output()
        }
        // A fresh plateau/new peak or meaningful reversal starts a new causal
        // history. Never refresh an old peak's time without observing that value.
        if observedAt-peakTime>0.350 || amount>=peak || amount-previousAmount>=0.02
            || (state.decreasingSteps==0 && amount>=previousAmount) {
            seed(amount,at:observedAt);return output()
        }
        // Cumulative evidence admits smooth high-rate observations. A large
        // first change is still only ONE step; a distinct >=.02 continuation is
        // required. Two-step tracking corrections remain an explicit limitation.
        let decreased=evidence-amount>=0.02 && amount<previousAmount
        if decreased {
            state.evidence=Word32(amount);state.decreasingSteps=min(2,state.decreasingSteps+1)
        }
        // Time passing alone must not arm: the endpoint itself must add fresh
        // opening evidence. The caller must suppress firing on acquired=true.
        if decreased,state.decreasingSteps>=2,observedAt-peakTime>=0.020,
           peak-amount>=0.20,amount<=0.70 {
            state.baseline=Word32(amount);clearCandidate();return output(acquired:true)
        }
        return output()
    }
}
