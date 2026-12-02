import Foundation
import simd

@main enum PewSequenceConfidenceTests {
    static var checks=0
    static func check(_ ok:Bool,_ reason:String){checks+=1;if !ok{fatalError(reason)}}
    static let index:Set<Int>=[1,6,7,8,9,10,12,22]
    static let thumb:Set<Int>=[2,3,5]
    static let support=Set(11...25)
    static let grouped=index.union(thumb).union(support)
    static func flags(_ slot:Int)->UInt8 {
        (index.contains(slot) ? 1:0) | (thumb.contains(slot) ? 2:0) | (support.contains(slot) ? 4:0)
    }
    static func source(mask:UInt32=KleptonHandJoints.mask)->KleptonHandSample {
        var poses=[Float](repeating:0,count:182)
        for slot in 1..<26 {
            poses[slot*7]=Float(slot)*0.004
            poses[slot*7+1]=Float(slot%5)*0.005
            poses[slot*7+2]=Float(slot%3)*0.006
            poses[slot*7+6]=1
        }
        return .init(joints:.init(poses:poses,valid:KleptonHandJoints.mask,tracked:mask))
    }
    static func set(_ sample:inout KleptonHandSample,slot:Int,point:SIMD3<Float>?) {
        switch slot {
        case 1:sample.wrist=point
        case 2:sample.thumbBase=point
        case 3:sample.thumbKnuckle=point
        case 5:sample.thumb=point
        case 8:sample.indexMiddle=point
        case 9:sample.indexDistal=point
        default:
            let finger=(slot-6)/5,offset=(slot-6)%5
            switch offset {
            case 0:sample.fingers[finger].base=point
            case 1:sample.fingers[finger].knuckle=point
            case 2:sample.fingers[finger].middle=point
            case 3:sample.fingers[finger].distal=point
            default:sample.fingers[finger].tip=point
            }
        }
    }
    static func derived(_ sample:KleptonHandSample)->UInt8? {
        let before=KleptonPewTrace.Sample(sample)
        let value=KleptonPewSequenceDiagnostics.inferredJointGroups(for:sample)
        check(before==KleptonPewTrace.Sample(sample),"derivation leaves every sample field and scalar bit unchanged")
        return value
    }
    static func pose(_ side:Int,_ closing:Bool)->KleptonHandSample {
        let rotation=simd_quatf(angle:Float(0.7),axis:simd_normalize(SIMD3<Float>(1,2,3)))
        func p(_ v:SIMD3<Float>)->SIMD3<Float>{rotation.act(SIMD3(v.x*(side==1 ? -1:1),v.y,v.z))+SIMD3(1,0.4,-1)}
        let knuckles=[SIMD3<Float>(-0.025,0.07,0),SIMD3(0,0.08,0),SIMD3(0.02,0.075,0),SIMD3(0.045,0.06,0)]
        var fingers=knuckles.map {v in
            let tip=v*0.75+SIMD3<Float>(0,0.025,0)
            return KleptonFingerSample(base:p(v*0.5),knuckle:p(v),tip:p(tip),middle:p(v+(tip-v)/3),distal:p(v+(tip-v)*2/3))
        }
        func segment(_ degrees:Float,_ length:Float)->SIMD3<Float>{let a=degrees * .pi/180;return SIMD3(0,cos(a)*length,sin(a)*length)}
        let middle=knuckles[0]+segment(0,0.038),distal=middle+segment(closing ? 45:0,0.025)
        fingers[0].tip=p(distal+segment(closing ? 65:0,0.018))
        fingers[0].middle=p(middle);fingers[0].distal=p(distal)
        return .init(tracked:true,wrist:p(.zero),thumb:p(SIMD3(-0.10,0.06,0)),thumbBase:p(SIMD3(-0.02,0.01,0)),
            thumbKnuckle:p(SIMD3(-0.05,0.03,0)),indexMiddle:p(middle),indexDistal:p(distal),fingers:fingers,trackedJointMask:KleptonHandJoints.mask)
    }
    static func diagnosticOutput(_ gate:KleptonPewPew.Gate,_ band:Int)->KleptonPewPew.Output {
        var value=KleptonPewPew.Output();value.gate=gate;value.indexBand=band;value.posture=gate == .ready;value.closing=band>=4;return value
    }
    static func field(_ summary:String,_ key:String)->String{String(summary.split(separator:" ").first{$0.hasPrefix(key+"=")}!.dropFirst(key.count+1))}
    static func main() {
        let complete=source()
        check(derived(complete)==0,"fully tracked source is known, not unavailable")
        check(derived(source(mask:0))==7,"finite valid points with no tracked bits set all inferred groups")
        for slot in 1..<26 {
            let result=derived(source(mask:KleptonHandJoints.mask & ~(1<<slot)))
            check(result==flags(slot),"production joint-to-sample slot mapping \(slot)")
        }
        check(derived(source(mask:KleptonHandJoints.mask & ~(1<<12)))==5,"middle MCP confidence overlaps index/palm and support")
        check(derived(source(mask:KleptonHandJoints.mask & ~(1<<22)))==5,"little MCP confidence overlaps index/palm and support")
        var irrelevant=source();irrelevant.trackedJointMask=UInt32.max & ~UInt32(1<<4)
        irrelevant.fingers[0].middle=SIMD3(.nan,0,0);irrelevant.fingers[0].distal=nil
        check(derived(irrelevant)==0,"unsupported thumb slot and duplicate index aliases do not replace canonical fields")
        for desired:UInt8 in 0...7 {
            var sample=source()
            if desired&1 != 0 {sample.trackedJointMask! &= ~(1<<8)}
            if desired&2 != 0 {sample.trackedJointMask! &= ~(1<<5)}
            if desired&4 != 0 {sample.trackedJointMask! &= ~(1<<18)}
            check(derived(sample)==desired,"all existing three-bit combinations preserved")
        }
        for slot in grouped.sorted() {
            var missing=source();set(&missing,slot:slot,point:nil)
            check(derived(missing)==nil,"missing required point is unavailable, not inferred: \(slot)")
            for axis in 0..<3 {for bad:Float in [.nan,.infinity,-.infinity] {
                var malformed=source(),point=SIMD3<Float>(0.1,0.1,0.1);point[axis]=bad
                set(&malformed,slot:slot,point:point)
                check(derived(malformed)==nil,"nonfinite required point is unavailable: \(slot)/\(axis)")
            }}
        }
        var legacy=source();legacy.trackedJointMask=nil
        check(derived(legacy)==nil,"absent confidence source remains unavailable")
        legacy=source();for i in 1...3 {legacy.fingers[i].middle=nil;legacy.fingers[i].distal=nil}
        check(derived(legacy)==nil,"legacy support geometry cannot be fabricated")
        var lost=source();lost.tracked=false
        check(derived(lost)==nil,"whole-hand loss cannot supply confidence")
        for count in [0,1,3,5,16] {
            var malformed=source();malformed.fingers = .init(repeating:.init(),count:count)
            check(derived(malformed)==nil,"malformed finger count is unavailable")
        }
        // Exact existing summary shape, with only the missing optional metadata
        // now supplied. This is a coarse first-blocker attribution, not a score.
        for desired:UInt8 in 0...7 {
            var sample=source();sample.trackedJointMask = KleptonHandJoints.mask
            if desired&1 != 0 {sample.trackedJointMask! &= ~(1<<7)}
            if desired&2 != 0 {sample.trackedJointMask! &= ~(1<<3)}
            if desired&4 != 0 {sample.trackedJointMask! &= ~(1<<13)}
            var plain=KleptonPewSequenceDiagnostics(),observed=KleptonPewSequenceDiagnostics()
            for (i,output) in [diagnosticOutput(.ready,2),diagnosticOutput(.ready,4),diagnosticOutput(.support,5)].enumerated() {
                let time=1+Double(i)*0.01
                _=plain.observe(output,observedAt:time,now:time,weaponRole:true,context:1)
                _=observed.observe(output,observedAt:time,now:time,weaponRole:true,context:1,
                    inferredJointGroups:KleptonPewSequenceDiagnostics.inferredJointGroups(for:sample))
            }
            let a=plain.summary(at:6)!,b=observed.summary(at:6)!
            check(field(a,"confidence")=="0,1,0,0,0","old omitted caller is demonstrably unavailable")
            let flags=(0..<3).map{desired&(1<<$0) != 0 ? "1":"0"}.joined(separator:",")
            check(field(b,"confidence")=="1,0,"+flags,"derived metadata populates existing overlapping flags")
            check(a.split(separator:" ").filter{!$0.hasPrefix("confidence=")}==b.split(separator:" ").filter{!$0.hasPrefix("confidence=")},"no schema, counters or sequence interpretation change")
        }
        // Real stateful recognizer comparisons include pulls, missing points,
        // inferred support, resets and both hand roles. Observing confidence
        // cannot alter the input, output or subsequent recognizer state.
        var pressed=0,comparisons=0
        for side in 0...1 {
            var plain=KleptonPewPew(),observed=KleptonPewPew(),diagnostics=KleptonPewSequenceDiagnostics()
            for i in 0..<800 {
                let now=1+Double(i)/90
                var sample=pose(side,i%80>=40)
                if i%197==0 {sample.indexDistal=nil}
                if i%113==0 {sample.trackedJointMask! &= ~(1<<13)}
                if i%211==0 {plain.reset(at:now);observed.reset(at:now)}
                let before=KleptonPewTrace.Sample(sample)
                let a=plain.update(sample,side:side,scale:1,observedAt:now,now:now,context:1)
                let b=observed.update(sample,side:side,scale:1,observedAt:now,now:now,context:1)
                let state=observed.traceState()
                let confidence=KleptonPewSequenceDiagnostics.inferredJointGroups(for:sample)
                _=diagnostics.observe(b,observedAt:now,now:now,weaponRole:true,context:1,inferredJointGroups:confidence)
                check(KleptonPewPew.TraceOutput(a)==KleptonPewPew.TraceOutput(b),"confidence observer changes no recognizer output")
                check(plain.traceState()==observed.traceState() && state==observed.traceState(),"confidence observer changes no current/future recognizer state")
                check(before==KleptonPewTrace.Sample(sample),"confidence observer changes no consumed sample bits")
                if a.pressed {pressed+=1};comparisons+=1
            }
        }
        check(pressed>0,"recognizer parity exercises active presses")
        print("\(checks) sequence-confidence checks passed; \(comparisons) stateful recognizer comparisons unchanged, \(pressed) pressed outputs. Coarse metadata only; no physical accuracy or gesture change claimed.")
    }
}
