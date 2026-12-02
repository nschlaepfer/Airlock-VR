import Foundation
import simd

// Independent anatomy fixture: consume the existing Valve reference asset,
// never generate flexion using the recognizer's own handedness convention.
// Source data: ValveSoftware/steamvr_unity_plugin, BSD-3-Clause; converted by
// runtime/openvr/tools/gen_hand_poses.py into OpenVR's right-handed space.
@main enum PewReferenceGeometryTests {
    static let parents=[-1,0,1,2,3,4,1,6,7,8,9,1,11,12,13,14,1,16,17,18,19,1,21,22,23,24,0,0,0,0,0]
    static var checks=0,failures=0
    static func check(_ ok:Bool,_ why:String) {
        checks+=1;if !ok {failures+=1;if failures<16 {print("FAIL: \(why)")}}
    }
    static func read(_ name:String,_ source:String)throws->[[[Float]]] {
        let marker="kRef\(name)[2][31][7] = {"
        guard let start=source.range(of:marker),let end=source.range(of:"};",range:start.upperBound..<source.endIndex) else {throw CocoaError(.coderInvalidValue)}
        let body=String(source[start.upperBound..<end.lowerBound])
        let regex=try NSRegularExpression(pattern:#"[-+]?[0-9]*\.?[0-9]+(?:[eE][-+]?[0-9]+)?(?=f)"#)
        let rows=body.components(separatedBy:"\n").compactMap {line->[Float]? in
            let matches=regex.matches(in:line,range:NSRange(line.startIndex...,in:line))
            if matches.isEmpty{return nil}
            precondition(matches.count==7)
            return matches.map{Float(String(line[Range($0.range,in:line)!]))!}
        }
        precondition(rows.count==62)
        return [Array(rows[..<31]),Array(rows[31...])]
    }
    static func model(_ open:[[Float]],_ fist:[[Float]],index:Float)->[SIMD3<Float>] {
        var p=[SIMD3<Float>](repeating:.zero,count:31)
        var q=[simd_quatf](repeating:simd_quatf(angle:0,axis:SIMD3(1,0,0)),count:31)
        for i in 0..<31 {
            let t:Float=(6...10).contains(i) ? index:(11...25).contains(i) ? 1:0
            let a=open[i],b=fist[i]
            let local=SIMD3(a[0],a[1],a[2])*(1-t)+SIMD3(b[0],b[1],b[2])*t
            let rotation=simd_slerp(simd_quatf(vector:SIMD4(a[3],a[4],a[5],a[6])),simd_quatf(vector:SIMD4(b[3],b[4],b[5],b[6])),t)
            let parent=parents[i]
            if parent<0 {p[i]=local;q[i]=rotation}
            else {p[i]=p[parent]+q[parent].act(local);q[i]=q[parent]*rotation}
        }
        return p
    }
    static func main()throws {
        precondition(CommandLine.arguments.count==2)
        let text=try String(contentsOfFile:CommandLine.arguments[1],encoding:.utf8)
        let open=try read("Open",text),fist=try read("Fist",text)
        for hand in 0...1 {
            let neutral=model(open[hand],fist[hand],index:0)
            let pulled=model(open[hand],fist[hand],index:0.5)
            let closed=model(open[hand],fist[hand],index:1)
            // Verify the named fist actually folds the chain. Net tip motion
            // along a world axis is not a curl test: a fully folded fingertip
            // can return past its starting plane.
            check(simd_distance(closed[10],closed[7])<simd_distance(neutral[10],neutral[7]),"reference fist folds the index chain")
            for scale:Float in [0.7,1,1.4] {for rotation:Float in [0,0.7,2.4] {for hz in [60,90,120] {
                let rot=simd_quatf(angle:rotation,axis:simd_normalize(SIMD3<Float>(1,2,3)))
                func sample(_ points:[SIMD3<Float>])->KleptonHandSample {
                    var raw=[Float](repeating:0,count:182)
                    for i in 1..<26 {
                        let p=rot.act(points[i]*scale)+SIMD3<Float>(1,0.4,-1)
                        raw.replaceSubrange(i*7..<(i*7+7),with:[p.x,p.y,p.z,0,0,0,1])
                    }
                    return KleptonHandSample(joints:.init(poses:raw,valid:KleptonHandJoints.mask,tracked:KleptonHandJoints.mask))
                }
                let n=sample(neutral),p=sample(pulled),f=sample(closed)
                var detector=KleptonPewPew(),time=1.0
                func step(_ s:KleptonHandSample)->KleptonPewPew.Output {
                    time+=1/Double(hz)
                    return detector.update(s,side:hand,scale:scale,observedAt:time,now:time,context:1)
                }
                for _ in 0..<8 {check(!step(f).pressed,"closed startup cannot fire")}
                for _ in 0..<8 {check(!step(n).pressed,"reference neutral arms without firing")}
                check(!step(p).pressed,"fresh pull begins dwell")
                check(step(p).pressed,"reference half curl fires")
                check(step(f).pressed,"full curl stays held")
                check(!step(n).pressed,"reference extension releases")
                check(!step(p).pressed,"new pull begins a new dwell")
                check(step(p).pressed,"repeated reference pull fires")
                // A side-label error must fail, not turn hyperextension into
                // flexion by taking an absolute angle.
                var swapped=KleptonPewPew()
                for _ in 0..<8 {time+=0.02;_ = swapped.update(n,side:1-hand,scale:scale,observedAt:time,now:time,context:1)}
                for _ in 0..<8 {time+=0.02;check(!swapped.update(f,side:1-hand,scale:scale,observedAt:time,now:time,context:1).pressed,"opposite chirality cannot fire")}
            }}}
        }
        print("\(checks) Valve-reference hand checks; \(failures) failures. Reference anatomy, not physical headset acceptance.")
        if failures>0 {exit(1)}
    }
}
