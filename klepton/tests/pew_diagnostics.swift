import Foundation
@main enum PewDiagnosticsTests {
    static var n=0
    static func check(_ value:Bool,_ why:String){n+=1;if !value{fatalError(why)}}
    static func field(_ text:String,_ key:String)->String {
        text.split(separator:" ").first{$0.hasPrefix(key+"=")}.map{String($0.dropFirst(key.count+1))} ?? ""
    }
    static func main() {
        var log=KleptonPewDiagnostics(),time=0.0,lines=[String]()
        var out=KleptonPewPew.Output();out.gate = .ready;out.indexBand=2
        // Longer than the old lifetime log budget: later attempts stay visible.
        for i in 0...12_000 {
            time=Double(i)*0.1
            if let s=log.observe(out,at:time,weapon:true) {lines.append(s)}
        }
        check(lines.count==240,"5-second maximum cadence persists beyond loading")
        check(field(lines.last!,"window")=="240","no lifetime64 cutoff")
        for line in lines {
            let samples=Int(field(line,"samples"))!
            let gates=field(line,"gates").split(separator:",").map{Int($0)!}
            let bends=field(line,"bends").split(separator:",").map{Int($0)!}
            check(gates.count==17 && gates.reduce(0,+)==samples,"fixed gate bins account for every sample")
            check(bends.count==6 && bends.reduce(0,+)==samples,"fixed curl bins account for every sample")
            check(gates[KleptonPewPew.Gate.ready.rawValue]==samples && bends[2]==samples,"semantic classification remains visible")
        }
        check(log.observe(out,at:time+1,weapon:false)==nil,"role change starts a separate window")
        let role=log.observe(out,at:time+6,weapon:false,blocked:true)!
        check(field(role,"role")=="0","window carries the current routing role")
        let gates=field(role,"gates").split(separator:",").map{Int($0)!}
        check(gates[KleptonPewPew.Gate.blocked.rawValue]==1,"physical input block outranks recognizer readiness")
        check(log.observe(out,at:.nan,weapon:true)==nil,"invalid time resets without emitting")
        check(log.observe(out,at:1,weapon:true,reserved:true)==nil,"clock recovery starts fresh")
        let reserved=log.observe(out,at:6,weapon:true,reserved:true)!
        check(field(reserved,"samples")=="2","pre-reset observations cannot leak into a new window")
        check(field(reserved,"gates").split(separator:",").last=="2","teleport reservation overrides gun-ready label")
        check(log.observe(out,at:40,weapon:true)==nil,"long observation gap drops old partial window")
        check(log.observe(out,at:39,weapon:true)==nil,"backwards time cannot emit stale summaries")
        let recovered=log.observe(out,at:44,weapon:true)!
        check(field(recovered,"samples")=="2","backwards-clock reset isolates the window")
        print("\(n) bounded Pew diagnostic checks passed; no control behavior or physical acceptance inferred.")
    }
}
