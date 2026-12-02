import Foundation
import simd
@main enum PewSequenceDiagnosticsTests {
    static var checks=0
    static func check(_ value:Bool,_ why:String) {checks+=1;if !value {fatalError(why)}}
    static func output(_ gate:KleptonPewPew.Gate,_ band:Int)->KleptonPewPew.Output {
        var o=KleptonPewPew.Output();o.gate=gate;o.indexBand=band
        o.posture=[.ready,.dwell,.pressed].contains(gate);o.pressed=gate == .pressed
        o.closing=o.posture && band>=4;return o
    }
    static func numbers(_ text:String,_ key:String)->[Int] {
        let raw=text.split(separator:" ").first{$0.hasPrefix(key+"=")}!
        return raw.dropFirst(key.count+1).split(separator:",").map{Int($0)!}
    }
    static func signature(_ o:KleptonPewPew.Output)->String {
        "\(o.pressed),\(o.closing),\(o.posture),\(o.reason.rawValue),\(o.gate.rawValue),\(o.indexBand)"
    }
    static func pose(pip:Float=0,dip:Float=0,mcp:Float=0,splay:Float=0,
                     scale:Float=1,hand:Int=1,ratio:Float=1,rotation:Float=0.7,
                     thumbApproach:Float=0,thumbUp:Bool=true,support:Bool=true)->KleptonHandSample {
        let rotation=simd_quatf(angle:rotation,axis:simd_normalize(SIMD3<Float>(1,2,3)))
        func p(_ v:SIMD3<Float>)->SIMD3<Float>{rotation.act(SIMD3(v.x*(hand==1 ? -1:1),v.y,v.z)*scale)+SIMD3(1,0.4,-1)}
        let k=[SIMD3<Float>(-0.025,0.07,0),SIMD3(0,0.08,0),SIMD3(0.02,0.075,0),SIMD3(0.045,0.06,0)]
        var fingers=k.map {v in
            KleptonFingerSample(base:p(v*0.5),knuckle:p(v),tip:p(v*0.75+SIMD3(0,support ? 0.025:0.07,0)))
        }
        let spread=simd_quatf(angle:splay * .pi/180,axis:SIMD3(0,0,1))
        func segment(_ degrees:Float,_ length:Float)->SIMD3<Float> {
            let a=degrees * .pi/180
            return spread.act(SIMD3(0,cos(a)*length*ratio,sin(a)*length*ratio))
        }
        let middle=k[0]+segment(mcp,0.038)
        let distal=middle+segment(mcp+pip,0.025)
        let tip=distal+segment(mcp+pip+dip,0.018)
        fingers[0].tip=p(tip)
        return .init(tracked:true,wrist:p(.zero),thumb:thumbUp ? p(SIMD3(-0.10+thumbApproach,0.06,0)):fingers[0].tip,
                     thumbBase:p(SIMD3(-0.02,0.01,0)),thumbKnuckle:p(SIMD3(-0.05,0.03,0)),
                     indexMiddle:p(middle),indexDistal:p(distal),fingers:fingers)
    }

    static func main() {
        let ready=output(.ready,2),closing=output(.ready,4),support=output(.support,5)
        let disarmed=output(.neutral,2),press=output(.pressed,5)
        func run(_ items:[KleptonPewPew.Output])->(String,String) {
            var d=KleptonPewSequenceDiagnostics(),old=KleptonPewDiagnostics()
            for (i,item) in items.enumerated() {
                let t=1+Double(i)*0.02
                _=d.observe(item,observedAt:t,now:t,weaponRole:true,context:1)
                _=old.observe(item,at:t,weapon:true)
            }
            return(d.summary(at:6)!,old.observe(disarmed,at:6,weapon:true)!)
        }
        let a=run([disarmed,ready,closing,support,disarmed])
        let b=run([disarmed,support,closing,ready,disarmed])
        check(a.1==b.1,"legacy summaries cannot distinguish the two orders")
        check(numbers(a.0,"closing_gates")[10]==1,"ready then closing then support has ordered evidence")
        check(numbers(b.0,"closing_gates").reduce(0,+)==0,"ordinary unsupported bend never called failed shooting")
        check(numbers(a.0,"confidence")==[0,1,0,0,0],"nil confidence explicitly unavailable")
        var d=KleptonPewSequenceDiagnostics()
        for i in 0..<10000 {
            _=d.observe(support,observedAt:1+Double(i)*0.0001,now:1+Double(i)*0.0001,weaponRole:true,context:1)
        }
        check(numbers(d.summary(at:6)!,"ends").reduce(0,+)==0,"unqualified hand movement produces no episodes")
        d = .init()
        _=d.observe(ready,observedAt:1,now:1.03,weaponRole:true,context:1)
        _=d.observe(closing,observedAt:1.01,now:1.04,weaponRole:true,context:1)
        _=d.observe(support,observedAt:1.02,now:1.05,weaponRole:true,context:1,inferredJointGroups:5)
        for i in 0..<100 {_=d.observe(support,observedAt:1.02,now:1.05+Double(i)/1000,weaponRole:true,context:1)}
        let dup=d.summary(at:6.03)!
        check(numbers(dup,"duplicates")==[100],"duplicate tracking samples counted independently")
        check(numbers(dup,"closing_gates")[10]==1,"duplicates cannot multiply first blocker")
        check(numbers(dup,"confidence")==[1,0,1,0,1],"coarse overlapping inferred groups retained without positions")
        d = .init()
        _=d.observe(ready,observedAt:1,now:1,weaponRole:true,context:1)
        _=d.observe(output(.thumbContact,0),observedAt:1.01,now:1.01,weaponRole:true,context:1,inferredJointGroups:0)
        let thumb=d.summary(at:6)!
        check(numbers(thumb,"blocker_bends")==[1,0,0,0,0,0],"early thumb rejection means unmeasured index not straight index")
        check(numbers(thumb,"confidence")==[1,0,0,0,0],"known all tracked differs from unavailable")
        d = .init()
        _=d.observe(ready,observedAt:1,now:1,weaponRole:true,context:1)
        _=d.observe(closing,observedAt:1.01,now:1.01,weaponRole:true,context:1)
        _=d.observe(ready,observedAt:1.02,now:1.02,weaponRole:true,context:2)
        _=d.observe(ready,observedAt:1.03,now:1.03,weaponRole:false,context:2)
        check(numbers(d.summary(at:6)!,"ends")==[0,0,0,1,1,0],"context and role fence attribution")
        d = .init()
        _=d.observe(ready,observedAt:1,now:1,weaponRole:true,context:1)
        _=d.observe(ready,observedAt:1,now:1.01,weaponRole:true,context:1,blocked:true)
        check(numbers(d.summary(at:6)!,"ready_gates")[15]==1,"external block is visible even during duplicate observation")
        d = .init()
        _=d.observe(ready,observedAt:1,now:1,weaponRole:true,context:1)
        _=d.observe(output(.tracking,0),observedAt:1,now:1.01,weaponRole:true,context:1)
        check(numbers(d.summary(at:6)!,"ready_gates")[1]==1,"tracking loss is event not new observed finger motion")
        let good=run([ready,closing,press,press,ready,closing,ready]).0
        check(numbers(good,"ends")[0]==1 && numbers(good,"ends")[1]==1,"held press counted once and return without press is separate")
        for fault in 0..<5 {
            d = .init()
            _=d.observe(ready,observedAt:10,now:10,weaponRole:true,context:1)
            _=d.observe(support,observedAt:10.01,now:10.01,weaponRole:true,context:1)
            if fault==0 {_=d.summary(at:9)}
            else if fault==1 {_=d.summary(at:.nan)}
            else if fault==2 {_=d.observe(ready,observedAt:9,now:9,weaponRole:true,context:1)}
            else if fault==3 {_=d.observe(ready,observedAt:9,now:10.02,weaponRole:true,context:1)}
            else {_=d.observe(ready,observedAt:.nan,now:10.02,weaponRole:true,context:1)}
            let base=fault==3 ? 10.03:9.03
            _=d.observe(disarmed,observedAt:base,now:base,weaponRole:true,context:1)
            check(d.summary(at:base+4)==nil,"clock reset starts fresh five-second window")
            let recovered=d.summary(at:base+5)!
            check(numbers(recovered,"ends").reduce(0,+)==0,"clock reset discards old partial-window outcomes")
        }
        // Production parity: identical stateful inputs/reset calls, with only
        // the second recognizer observed. Includes late/duplicate observations,
        // tracking and joint loss, support/clearance changes and external epochs.
        var parity=0,recognized=0
        for hand in 0...1 {
            var plain=KleptonPewPew(),watched=KleptonPewPew(),observer=KleptonPewSequenceDiagnostics()
            var t=1.0,observed=1.0,context:UInt64=1
            for i in 0..<24000 {
                t+=1/90
                if i%31 != 0 {observed=t-([0.0,0.03,0.08][(i/300)%3])}
                if i%997==0 {context+=1;plain.reset(at:t);watched.reset(at:t)}
                var p=pose(pip:i%100<40 ? 0:45,dip:i%100<40 ? 0:20,hand:hand)
                switch (i/100)%9 {
                case 1:p.thumb=p.fingers[0].tip
                case 2:p=pose(hand:hand,support:false)
                case 3:if i%100<7 {p.tracked=false}
                case 4:if i%100<7 {p.indexMiddle=nil}
                case 5:p=pose(pip:45,dip:20,hand:hand,thumbApproach:0.025)
                default:break
                }
                let a=plain.update(p,side:hand,scale:1,observedAt:observed,now:t,context:context)
                let b=watched.update(p,side:hand,scale:1,observedAt:observed,now:t,context:context)
                _=observer.observe(b,observedAt:observed,now:t,weaponRole:i%389 != 0,context:context,
                    blocked:i%521==0,reserved:i%733==0)
                check(signature(a)==signature(b),"passive observer changes no production output field")
                if b.pressed {recognized+=1};parity+=1
            }
        }
        check(recognized>0,"parity covers active recognized firing as well as refusal")
        d = .init();var lines=[String]()
        for i in 0...100000 {
            let t=Double(i)/100
            if let line=d.observe([ready,closing,press,support][i%4],observedAt:t,now:t,weaponRole:true,context:1){lines.append(line)}
        }
        check(lines.count==200,"five-second emission ceiling persists")
        check(lines.allSatisfy{$0.utf8.count<768},"summary length bounded")
        d = .init()
        for i in 0..<1_000_010 {
            let t=1+Double(i)*0.000001
            _=d.observe(ready,observedAt:t,now:t,weaponRole:true,context:1)
            _=d.observe(press,observedAt:t+0.0000001,now:t+0.0000001,weaponRole:true,context:1)
        }
        let saturated=d.summary(at:6)!
        check(numbers(saturated,"observations")==[1_000_000],"observation counter saturates")
        check(numbers(saturated,"ends")==[1_000_000,0,0,0,0,0],"episode counts saturate together")
        print("\(checks) sequence-diagnostic checks passed; \(parity) production-output comparisons identical; \(recognized) pressed outputs exercised; 200 bounded summaries; saturation passed. Physical usability remains unverified.")
        print("WIRE \(a.0)")
        print("WIRE \(saturated)")
    }
}
