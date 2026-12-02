import Foundation
@main enum TeleportDiagnosticsTests {
    static var checks=0
    static func check(_ ok:Bool,_ why:String){checks+=1;if !ok{fatalError(why)}}
    static func fields(_ text:String)->[String:String] {
        Dictionary(uniqueKeysWithValues:text.split(separator:" ").map{let p=$0.split(separator:"=");return (String(p[0]),String(p[1]))})
    }
    static func main() {
        var log=KleptonTeleportDiagnostics(),lines=[String]()
        for i in 0...12_000 {
            if let line=log.observe(.init(aiming:true,phase:.aiming),at:Double(i)*0.1,hand:0,
                enabled:true,roomAllows:true,gestureAvailable:true,observationAge:0.04){lines.append(line)}
        }
        check(lines.count==240,"bounded five-second cadence survives a long session")
        for line in lines {
            let f=fields(line),samples=Int(f["samples"]!)!
            let phases=f["phases"]!.split(separator:",").map{Int($0)!}
            let reasons=f["reasons"]!.split(separator:",").map{Int($0)!}
            check(phases.count==5 && phases.reduce(0,+)==samples && phases[4]==samples,"every render observation is classified")
            check(reasons.count==12 && reasons.reduce(0,+)==samples && reasons[0]==samples,"normal observations cannot invent cancellation reasons")
            check(f["events"]=="0,0,0" && f["gaps"]=="0","held aim cannot invent decisions or stalls")
        }
        // Report each reason once, but do not turn subsequent blocked frames
        // into multiple cancellations. Distinguish reason samples from events.
        log = .init();var t=1.0
        for reason in KleptonTeleportIntent.Cancellation.allCases {
            _=log.observe(.init(aiming:false,event:.cancelled,cancellation:reason),at:t,hand:1,
                enabled:true,roomAllows:true,gestureAvailable:true,observationAge:0.04);t+=0.02
        }
        for _ in 0..<20 {
            _=log.observe(.init(aiming:false,cancellation:.gestureInterrupted),at:t,hand:1,
                enabled:true,roomAllows:true,gestureAvailable:true,observationAge:0.04);t+=0.02
        }
        let f=fields(log.observe(nil,at:7,hand:1,enabled:false,roomAllows:false,gestureAvailable:false,observationAge:nil)!)
        check(f["events"]=="0,0,11","cancellation decisions counted once")
        let reasons=f["reasons"]!.split(separator:",").map{Int($0)!}
        check(reasons[6]==21 && reasons.dropFirst().filter{$0>0}.count==11,"all cancellation categories survive the window")
        check(f["gaps"]=="1","a render stall is recorded without granting control")
        check(log.observe(nil,at:.nan,hand:0,enabled:false,roomAllows:true,gestureAvailable:true,observationAge:.nan)==nil,"nonfinite time is rejected")
        _=log.observe(nil,at:10,hand:0,enabled:true,roomAllows:false,gestureAvailable:false,observationAge:0.12)
        let recovered=fields(log.observe(nil,at:15,hand:0,enabled:true,roomAllows:false,gestureAvailable:false,observationAge:0.12)!)
        check(recovered["samples"]=="2" && recovered["room"]=="2" && recovered["posture"]=="2","reset isolates physical/posture counters")
        check(recovered["age_ms"]=="120","bounded observation age is visible")
        check(log.observe(nil,at:14,hand:0,enabled:true,roomAllows:true,gestureAvailable:true,observationAge:0)==nil,"backwards time resets")
        check(log.observe(nil,at:19,hand:1,enabled:true,roomAllows:true,gestureAvailable:true,observationAge:0)==nil,"hand-role change separates windows")
        print("\(checks) passive teleport diagnostic checks passed; no physical quality claim.")
    }
}
