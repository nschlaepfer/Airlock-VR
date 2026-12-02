import Foundation

// Bounded-rate summaries survive loading screens and long sessions. Only
// fixed decision bins are logged: no joints, hand sizes, poses or room data.
// This observer never feeds a value back into gesture/action processing.
struct KleptonPewDiagnostics {
    private var began:Double?,last:Double?,role:Bool?
    private var sequence:UInt64=0
    private var samples=0
    private var gates=[Int](repeating:0,count:KleptonPewPew.Gate.allCases.count)
    private var bends=[Int](repeating:0,count:6)

    private mutating func clear(at time:Double?,role:Bool?) {
        began=time;last=time;self.role=role;samples=0
        gates = .init(repeating:0,count:gates.count);bends = .init(repeating:0,count:6)
    }
    mutating func observe(_ output:KleptonPewPew.Output,at now:Double,
                          weapon:Bool,blocked:Bool=false,reserved:Bool=false)->String? {
        guard now.isFinite else {clear(at:nil,role:nil);return nil}
        if began==nil || role != weapon || last.map({now<$0 || now-$0>10}) == true {
            clear(at:now,role:weapon)
        }
        last=now
        let gate:KleptonPewPew.Gate=blocked ? .blocked:reserved ? .reserved:output.gate
        let band=blocked || reserved || !(0..<6).contains(output.indexBand) ? 0:output.indexBand
        // A fixed memory footprint even if an invalid caller submits at an
        // unrealistic rate. These count render observations, not attempts.
        if samples<1_000_000 {samples+=1;gates[gate.rawValue]+=1;bends[band]+=1}
        guard now-began!>=5,sequence<UInt64.max else{return nil}
        sequence+=1
        let line="schema=1 role=\(weapon ? 1:0) window=\(sequence) samples=\(samples) gates=\(gates.map(String.init).joined(separator:",")) bends=\(bends.map(String.init).joined(separator:","))"
        clear(at:now,role:weapon)
        return line
    }
}
