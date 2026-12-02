import Foundation

@main enum GripDiagnosticsTests {
    static var checks=0
    static func check(_ ok:Bool,_ message:String) {checks+=1;if !ok {fatalError(message)}}
    static func fields(_ text:String)->[String:String] {
        Dictionary(uniqueKeysWithValues:text.split(separator:" ").map { part in
            let values=part.split(separator:"=",maxSplits:1);return (String(values[0]),String(values[1]))
        })
    }
    static func bins(_ text:String,_ field:String)->[Int] {fields(text)[field]!.split(separator:",").map{Int($0)!}}
    struct Driver {
        var log=KleptonGripDiagnostics()
        mutating func sample(_ time:Double,_ held:Bool=false,hand:Int=0,present:Bool=true,tracked:Bool=true,pose:Bool=true,
                             age:Double?=0.01,middle:Bool=true,ring:Bool=true,little:Bool=true,blocked:Bool=false)->String? {
            log.observe(at:time,hand:hand,gripHeld:held,observationPresent:present,sampleTracked:tracked,hasValidPose:pose,
                observationAge:age,middleAvailable:middle,ringAvailable:ring,littleAvailable:little,blocked:blocked)
        }
    }
    static func main() {
        var d=Driver()
        check(d.sample(0,true)==nil,"first held publication establishes state without emitting a press")
        _=d.sample(0.01,false) // clean/unattributed release
        _=d.sample(0.02,true)
        _=d.sample(0.03,false,present:false,tracked:false,pose:false,age:nil,middle:false,ring:false,little:false,blocked:true)
        _=d.sample(0.04,true)
        _=d.sample(0.05,false,age:0.2,ring:false)
        let first=d.sample(5,false)!
        check(fields(first)["schema"]=="1" && fields(first)["hand"]=="0","stable schema and caller hand label")
        check(fields(first)["samples"]=="7","counts final publications, including repeated open state")
        check(bins(first,"states")==[3,4],"held/open states account for every publication")
        check(bins(first,"edges")==[2,3],"initial held state must not fabricate a press")
        check(bins(first,"quality")==[1,1,1,0,1,1,2,1,1],"fixed quality bins independently record strict sample indicators")
        check(bins(first,"releases")==[1,2,1],"release with block and loss may overlap; clean release is unattributed")
        check(fields(first)["gaps"]=="1" && fields(first)["age_ms"]=="200","render gap and worst source age remain measurable")
        check(d.sample(5.01,true)==nil,"next window retains last publication state")
        let second=d.sample(10,true)!
        check(bins(second,"edges")==[1,0],"window boundary does not swallow a press edge")
        check(fields(second)["window"]=="2","summary rotation preserves sequence")

        var timing=Driver()
        _=timing.sample(0,false,age:-0.02)
        _=timing.sample(0.15,true,age:0.1)
        _=timing.sample(0.31,false,age:-0.02001)
        _=timing.sample(0.32,true,age:.nan)
        _=timing.sample(0.33,false,age:.infinity)
        _=timing.sample(0.34,true,age:nil)
        _=timing.sample(0.35,false,age:0.10001)
        let t=timing.sample(5,false,age:Double.greatestFiniteMagnitude)!
        let q=bins(t,"quality")
        check(q[3]==4 && q[4]==2,"future/nonfinite/missing ages differ from stale source ages")
        check(fields(t)["gaps"]=="2","only render gaps strictly beyond150ms count")
        check(fields(t)["age_ms"]=="10000","large finite age clamps before integer conversion")
        check(bins(t,"releases")==[0,3,0],"loss indicators use the release publication only")
        var huge=Driver()
        _=huge.sample(-Double.greatestFiniteMagnitude,true,age:0)
        let gap=huge.sample(Double.greatestFiniteMagnitude,false,age:0)!
        check(fields(gap)["gap_ms"]=="10000","finite timestamps whose difference overflows remain bounded")
        check(fields(gap)["gaps"]=="1","large gap is observed once, not filled with invented samples")

        var reset=Driver()
        _=reset.sample(10,true)
        check(reset.sample(.nan,false)==nil,"invalid time resets without emission")
        _=reset.sample(1,false)
        let afterNaN=reset.sample(6,false)!
        check(fields(afterNaN)["samples"]=="2" && bins(afterNaN,"edges")==[0,0],"invalid-clock recovery cannot invent a release")
        _=reset.sample(6.1,true)
        _=reset.sample(5,false)
        let backward=reset.sample(10,false)!
        check(fields(backward)["samples"]=="2" && bins(backward,"edges")==[0,0],"backward time isolates both counters and edge baseline")
        check(reset.sample(10.1,true,hand:2)==nil,"invalid hand label drops partial state")
        _=reset.sample(11,true,hand:1)
        let hand=reset.sample(16,true,hand:1)!
        check(fields(hand)["hand"]=="1" && bins(hand,"edges")==[0,0],"hand changes cannot inherit an edge from other hand")

        var persistent=Driver(),lines=[String]()
        for i in 0...12000 {if let line=persistent.sample(Double(i)*0.1,i%3==0) {lines.append(line)}}
        check(lines.count==240 && fields(lines.last!)["window"]=="240","5-second rate persists beyond a64-line lifetime cutoff")
        let expected:Set<String>=["schema","hand","window","samples","states","edges","quality","releases","gaps","gap_ms","age_ms","capped"]
        for line in lines {
            let f=fields(line)
            check(Set(f.keys)==expected,"wire schema contains only fixed counters and coarse capped timing")
            check(bins(line,"states").count==2 && bins(line,"states").reduce(0,+)==Int(f["samples"]!)!,"states account for every counted publication")
            check(bins(line,"quality").count==9 && bins(line,"edges").count==2 && bins(line,"releases").count==3,"bin widths remain fixed")
            check(line.utf8.count<512,"summary size stays bounded")
            check(!line.contains("catch") && !line.contains("success") && !line.contains("intent") && !line.contains("joint") && !line.contains("position") && !line.contains("room"),"no invented outcome labels or private spatial fields")
        }
        var bounded=Driver()
        for i in 0...1_000_001 {_=bounded.sample(0,i%2==0)}
        let cap=bounded.sample(5,false)!
        check(fields(cap)["samples"]=="1000000" && fields(cap)["capped"]=="1","unrealistic publication rate cannot grow counters without bound")
        check(bins(cap,"states").reduce(0,+)==1_000_000,"saturation preserves exact state accounting")
        print("\(checks) grip diagnostic checks passed: fixed bins, exact publication edges, privacy, rate, timing clamps and resets. No catches or player intent inferred.")
        print("Example schema: \(first)")
    }
}
