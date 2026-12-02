import Foundation
import simd

// Independent anatomy fixture: consume the existing Valve reference asset,
// never generate flexion using the recognizer's own handedness convention.
// Source data: ValveSoftware/steamvr_unity_plugin, BSD-3-Clause; converted by
// runtime/openvr/tools/gen_hand_poses.py into OpenVR's right-handed space.
@main enum PewPartialGeometryTests {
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
        let axes:[SIMD3<Float>]=[SIMD3(1,0,0),SIMD3(0,1,0),SIMD3(0,0,1),simd_normalize(SIMD3<Float>(1,2,3))]
        let rotations=[simd_quatf(angle:0,axis:axes[0]),simd_quatf(angle:0.7,axis:axes[0]),
            simd_quatf(angle:.pi/2,axis:axes[1]),simd_quatf(angle:.pi,axis:axes[2]),
            simd_quatf(angle:2.4,axis:axes[3]),simd_quatf(angle:-.pi/2,axis:axes[0])]
        func sample(_ points:[SIMD3<Float>],scale:Float=1,rotation:simd_quatf=simd_quatf(angle:0,axis:SIMD3(1,0,0)),noise:Float=0,seed:Int=0)->KleptonHandSample {
            var raw=[Float](repeating:0,count:182)
            for i in 1..<26 {
                // Explicit bounded sensor-position noise around independent
                // Valve anatomy. No pose is generated from the curl formula.
                let jitter=SIMD3<Float>(sin(Float(i*31+seed)),cos(Float(i*17+seed)),sin(Float(i*7+seed)))*noise
                let p=rotation.act((points[i]+jitter)*scale)+SIMD3<Float>(1,0.4,-1)
                raw.replaceSubrange(i*7..<(i*7+7),with:[p.x,p.y,p.z,0,0,0,1])
            }
            return KleptonHandSample(joints:.init(poses:raw,valid:KleptonHandJoints.mask,tracked:KleptonHandJoints.mask))
        }
        func losingDIP(_ original:KleptonHandSample,_ kind:Int)->KleptonHandSample {
            var s=original;s.trackedJointMask! &= ~(1<<9)
            if kind==0 {s.indexDistal=nil}
            else if kind==1 {s.indexDistal=s.indexMiddle} // Finite inferred collapse, not no anchor.
            else {s.indexDistal=SIMD3<Float>(.nan,0,0)}
            return s
        }
        var cases=0
        for hand in 0...1 {for scale:Float in [0.7,1,1.4] {for rotation in rotations {for noise:Float in [0,0.00075] {for hz in [60,90,120] {for kind in 0..<3 {
            let n=sample(model(open[hand],fist[hand],index:0),scale:scale,rotation:rotation,noise:noise)
            let p=sample(model(open[hand],fist[hand],index:0.5),scale:scale,rotation:rotation,noise:noise)
            let partial=losingDIP(p,kind),partialNeutral=losingDIP(n,kind)
            var detector=KleptonPewPew(),time=1.0
            func step(_ item:KleptonHandSample)->KleptonPewPew.Output {
                time+=1/Double(hz)
                return detector.update(item,side:hand,scale:scale,observedAt:time,now:time+0.03,context:1)
            }
            for _ in 0..<8 {check(!step(partial).pressed,"partial closed startup refuses")}
            for _ in 0..<16 {check(!step(n).pressed,"complete observed neutral arms")}
            check(!step(partialNeutral).pressed,"partial neutral continues established qualification")
            check(!step(partial).pressed,"new observed partial pull begins dwell")
            check(step(partial).pressed,"observed PIP-tip movement fires despite unavailable inner joint")
            check(step(p).pressed,"same held pose stays continuous when DIP returns")
            check(!step(partialNeutral).pressed,"observed fingertip extension releases across estimator change")
            check(!step(partial).pressed,"new partial pull begins fresh dwell")
            check(step(partial).pressed,"partial chain can repeat after observed release")
            var hidden=p;hidden.fingers[0].tip=nil
            check(!step(hidden).pressed,"missing fingertip cannot prove thumb separation")
            for _ in 0..<12 {check(!step(partial).pressed,"unobservable interruption cannot resume while closed")}
            cases+=1
        }}}}}}
        let required=[1,2,3,5,6,7,8,10,11,12,15,16,17,20,21,22,25]
        for hand in 0...1 {
            let n=sample(model(open[hand],fist[hand],index:0))
            let p=sample(model(open[hand],fist[hand],index:0.5))
            for bit in required+[-1] {
                var d=KleptonPewPew(),t=1.0
                for _ in 0..<12 {t+=0.02;_=d.update(n,side:hand,scale:1,observedAt:t,now:t,context:1)}
                var partial=losingDIP(p,1)
                if bit<0 {partial.trackedJointMask=nil} else {partial.trackedJointMask! &= ~(1<<bit)}
                for _ in 0..<8 {t+=0.02;check(!d.update(partial,side:hand,scale:1,observedAt:t,now:t,context:1).pressed,"inferred required palm/index/thumb/support cannot grant partial press")}
            }
            // Merely toggling a confidence flag cannot invent movement.
            for closed in [false,true] {
                var d=KleptonPewPew(),t=1.0
                for k in 0..<100 {
                    var s=closed ? p:n
                    if k%2==0 {s.trackedJointMask! &= ~(1<<9)}
                    t+=0.02;check(!d.update(s,side:hand,scale:1,observedAt:t,now:t,context:1).pressed,"stationary confidence flap cannot fire or bypass closed startup")
                }
            }
            var d=KleptonPewPew(),t=1.0,previous=false,rises=0
            for _ in 0..<12 {t+=0.02;_=d.update(n,side:hand,scale:1,observedAt:t,now:t,context:1)}
            for k in 0..<100 {
                var s=k%2==0 ? losingDIP(p,(k/2)%3):p
                if k%3==0 {s.trackedJointMask! &= ~(1<<9)}
                t+=0.02;let o=d.update(s,side:hand,scale:1,observedAt:t,now:t,context:1)
                if o.pressed && !previous {rises+=1};previous=o.pressed
            }
            check(rises==1,"one real pull cannot multiply through stationary estimator/confidence flaps")
            d = .init();t=1
            for _ in 0..<12 {t+=0.02;_=d.update(n,side:hand,scale:1,observedAt:t,now:t,context:1)}
            t+=0.02
            check(!d.update(p,side:hand,scale:1,observedAt:t,now:t,context:1).pressed,"complete observed pull starts dwell")
            t+=0.02
            check(d.update(losingDIP(p,1),side:hand,scale:1,observedAt:t,now:t,context:1).pressed,"DIP loss cannot erase dwell supported by observed endpoints")
            var opposite=KleptonPewPew();t=1
            for _ in 0..<12 {t+=0.02;_=opposite.update(n,side:1-hand,scale:1,observedAt:t,now:t,context:1)}
            for _ in 0..<12 {t+=0.02;check(!opposite.update(losingDIP(p,0),side:1-hand,scale:1,observedAt:t,now:t,context:1).pressed,"partial route still rejects backwards chirality")}
            for failure in 0..<4 {
                d = .init();t=1
                for _ in 0..<12 {t+=0.02;_=d.update(n,side:hand,scale:1,observedAt:t,now:t,context:1)}
                var partial=losingDIP(p,0)
                if failure==0 {partial.thumb=partial.fingers[0].tip}
                if failure==1 {partial.thumb=n.fingers[0].knuckle}
                if failure==2 {partial.indexMiddle=nil}
                if failure==3 {partial.tracked=false}
                for _ in 0..<8 {t+=0.02;check(!d.update(partial,side:hand,scale:1,observedAt:t,now:t,context:1).pressed,"contact, missing essential observation or full loss cannot fire")}
            }
            // A fixed near-threshold pose may straddle full/reduced scores.
            // Restoring DIP while endpoints stay still must not create a press.
            var mismatchCases=0
            for fraction in 1..<100 {
                let s=sample(model(open[hand],fist[hand],index:Float(fraction)/100))
                var full=KleptonPewPew(),reduced=KleptonPewPew();t=1
                for _ in 0..<12 {t+=0.02;_=full.update(n,side:hand,scale:1,observedAt:t,now:t,context:1);_=reduced.update(n,side:hand,scale:1,observedAt:t,now:t,context:1)}
                var a=KleptonPewPew.Output(),b=KleptonPewPew.Output()
                for _ in 0..<8 {t+=0.02;a=full.update(s,side:hand,scale:1,observedAt:t,now:t,context:1);b=reduced.update(losingDIP(s,0),side:hand,scale:1,observedAt:t,now:t,context:1)}
                if a.pressed && !b.pressed {
                    mismatchCases+=1
                    for _ in 0..<8 {t+=0.02;check(!reduced.update(s,side:hand,scale:1,observedAt:t,now:t,context:1).pressed,"stationary estimator restoration cannot create an edge")}
                }
            }
            check(mismatchCases>0,"independent motion contains a real method-boundary witness")
            // Small time-varying noise around a neutral hand does not fire.
            d = .init();t=1
            for seed in 0..<300 {
                var s=sample(model(open[hand],fist[hand],index:0),noise:0.00075,seed:seed)
                if seed>20 && seed%3 != 0 {s=losingDIP(s,seed%2)}
                t+=0.01;check(!d.update(s,side:hand,scale:1,observedAt:t,now:t,context:1).pressed,"neutral sensor noise and loss do not create a pull")
            }
            d = .init();t=1
            for _ in 0..<12 {t+=0.02;_=d.update(n,side:hand,scale:1,observedAt:t,now:t,context:1)}
            let observation=t+0.02;t=observation
            _=d.update(losingDIP(p,0),side:hand,scale:1,observedAt:observation,now:t,context:1)
            for _ in 0..<3 {t+=0.02;check(!d.update(losingDIP(p,0),side:hand,scale:1,observedAt:observation,now:t,context:1).pressed,"cached partial observation cannot complete dwell")}
            t+=0.2
            check(!d.update(losingDIP(p,0),side:hand,scale:1,observedAt:observation,now:t,context:1).pressed,"stale observation cannot fire")
            for _ in 0..<8 {t+=0.02;check(!d.update(losingDIP(p,0),side:hand,scale:1,observedAt:t,now:t,context:2).pressed,"new context cannot inherit partial qualification")}
        }
        print("\(checks) partial-index checks across \(cases) independent-reference angle/size/cadence/loss cases; \(failures) failures. No hidden-joint reconstruction or physical reliability claim.")
        if failures>0 {exit(1)}
    }
}
