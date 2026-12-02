import Foundation
import simd
@main enum PewPewTests {
    static var n=0
    static var failures:[String:Int]=[:]
    static func check(_ ok:Bool,_ reason:String){n+=1;if !ok{failures[reason,default:0]+=1}}
    static func pose(pip:Float=0,dip:Float=0,mcp:Float=0,splay:Float=0,
                     scale:Float=1,hand:Int=1,ratio:Float=1,rotation:Float=0.7,
                     thumbApproach:Float=0,thumbUp:Bool=true,support:Bool=true)->KleptonHandSample {
        let rotation=simd_quatf(angle:rotation,axis:simd_normalize(SIMD3<Float>(1,2,3)))
        // Right palm faces +Z in this canonical pose: its thumb is on +X.
        // Independent Valve reference-pose tests anchor this handedness.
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
    static func sample(_ curl:Float,scale:Float,hand:Int,thumbUp:Bool=true,support:Bool=true)->KleptonHandSample {
        pose(pip:100*curl,dip:65*curl,mcp:80*curl,scale:scale,hand:hand,thumbUp:thumbUp,support:support)
    }
    static func articulation() {
        // A segmented finger, not a fingertip placed directly on a threshold.
        for hand in 0...1 {for scale:Float in [0.7,1,1.4] {for ratio:Float in [0.85,1,1.15] {
        for rotation:Float in [0,0.7,2.4] {for hz in [60,90,120] {
            let dt=1/Double(hz)
            func p(_ pip:Float=0,_ dip:Float=0,_ mcp:Float=0,_ splay:Float=0,_ thumb:Float=0)->KleptonHandSample {
                pose(pip:pip,dip:dip,mcp:mcp,splay:splay,scale:scale,hand:hand,ratio:ratio,rotation:rotation,thumbApproach:thumb)
            }
            var detector=KleptonPewPew(),time=1.0
            func step(_ sample:KleptonHandSample)->KleptonPewPew.Output {
                time+=dt
                return detector.update(sample,side:hand,scale:scale,observedAt:time,now:time,context:1)
            }
            for _ in 0..<6 {check(!step(p(45,20)).pressed,"moderate bent startup requires neutral")}
            for _ in 0..<6 {check(!step(p()).pressed,"neutral arms hook")}
            check(!step(p(45,20)).pressed,"hook starts dwell")
            check(step(p(45,20)).pressed,"moderate PIP/DIP hook recognized without folding MCP")
            check(step(p(30,15)).pressed,"hysteresis holds through a small relaxation")
            check(!step(p(15,10)).pressed,"partial reopening releases without straightening completely")
            check(!step(p(45,20)).pressed,"repeat hook starts dwell")
            check(step(p(45,20)).pressed,"repeat hook recognized")
            _=step(p())
            // Small thumb movement and rigid pose changes must remain usable.
            check(!step(p(45,20,0,0,0.005)).pressed,"small thumb motion starts dwell")
            check(step(p(45,20,0,0,0.005)).pressed,"small thumb motion still allows a trigger")
            _=step(p())
            for _ in 0..<4 {check(!step(p(-60,-30)).pressed,"backwards extension never fires")}
            for _ in 0..<4 {check(!step(p(0,0,0,55)).pressed,"sideways finger spread never fires")}
            for degree:Float in [-3,2,5,-2,4,0] {check(!step(p(degree,degree)).pressed,"small angular noise cannot fire")}
            // Input invalidation must revoke a held trigger and require neutral.
            for invalid in 0..<9 {
                for _ in 0..<6 {_=step(p())}
                _=step(p(45,20));check(step(p(45,20)).pressed,"armed before interruption")
                var bad=p(45,20)
                switch invalid {
                case 0:bad.indexMiddle=nil
                case 1:bad.indexDistal=nil
                case 2:bad.indexMiddle=bad.fingers[0].knuckle
                case 3:bad.indexDistal=SIMD3(.nan,0,0)
                case 4:bad.fingers[3].knuckle=bad.fingers[0].knuckle
                case 5:bad.tracked=false
                case 6:bad.indexDistal=bad.indexDistal!+SIMD3(1,0,0)
                case 7:bad.fingers[3].knuckle=nil
                default:bad.thumb=bad.fingers[0].tip
                }
                let stopped=step(bad)
                check(!stopped.pressed && !stopped.posture,"invalid geometry revokes pending fire")
                for _ in 0..<6 {check(!step(p(45,20)).pressed,"recovered closed finger cannot refire")}
            }
            for _ in 0..<6 {_=step(p())}
            // Thumb moves toward index while the index hooks: a distinguishable
            // pinch approach must not become an early shot before contact.
            for _ in 0..<4 {check(!step(p(45,20,0,0,0.025)).pressed,"inward thumb approach is not gun intent")}
            for _ in 0..<4 {check(!step(p(45,20)).pressed,"thumb retraction cannot refire while index stays bent")}
            for _ in 0..<6 {_=step(p())}
            _=step(p(45,20));check(step(p(45,20)).pressed,"fresh neutral recovers after pinch cancellation")
            time+=dt
            check(!detector.update(p(45,20),side:1-hand,scale:scale,observedAt:time,now:time,context:1).pressed,"hand ownership change revokes a held trigger")
        }}}}}
    }
    /// Airlock (Build 95): a fast, deliberate curl fires near the threshold; slow squeezes, pulls that stop short and
    /// motion near the release point keep today's behavior. sample(c) bends MCP/PIP/DIP by 80/100/65 degrees per unit,
    /// so its curl amount is 245c/90.
    static func airlockFastPull() {
        for hand in 0...1 {for scale:Float in [0.7,1,1.4] {for hz in [60,90,120] {
            let dt=1/Double(hz)
            var detector=KleptonPewPew(),time=1.0
            func step(_ amount:Float)->KleptonPewPew.Output {
                time+=dt
                return detector.update(sample(amount*90/245,scale:scale,hand:hand),side:hand,scale:scale,observedAt:time,now:time,context:1)
            }
            func arm() {for _ in 0..<8 {_=step(0)}}
            // A quick pull: fires at 0.62, before the 0.65 threshold.
            arm()
            for a:Float in [0.30,0.42,0.54] {check(!step(a).pressed,"fast pull: not before two qualifying samples")}
            check(step(0.62).pressed,"fast pull fires before the threshold")
            check(step(0.70).pressed,"and keeps firing through it")
            // A slow squeeze never fires below the threshold.
            arm()
            var a:Float=0.30
            while a<0.64 {check(!step(a).pressed,"slow squeeze waits for the threshold");a+=Float(dt)*0.6}
            _=step(0.66);check(step(0.66).pressed,"slow squeeze still fires at the threshold")
            // A quick pull that stops short of the threshold doesn't fire.
            arm()
            for a:Float in [0.30,0.42,0.54] {_=step(a)}
            for _ in 0..<6 {check(!step(0.55).pressed,"a pull that stops at 0.55 does not fire")}
            // Fast motion that never reaches the lead band doesn't fire.
            arm()
            for a:Float in [0.20,0.32,0.44,0.48,0.49] {check(!step(a).pressed,"fast motion below 0.50 never fires")}
            // Re-arming after a shot is as fast as straightening the finger.
            arm()
            for a:Float in [0.30,0.42,0.54] {_=step(a)}
            check(step(0.62).pressed,"first shot")
            check(!step(0.10).pressed,"straightening releases")
            for a:Float in [0.30,0.42,0.54] {_=step(a)}
            check(step(0.62).pressed,"second fast shot without a full neutral dwell")
            // A tracking pop (one observation jumping most of the range) is not a fast pull: the threshold applies.
            arm()
            for _ in 0..<6 {check(!step(0.62).pressed,"a pop to 0.62 that stays there does not fire")}
            arm()
            _=step(0.10)
            check(!step(0.60).pressed,"a pop to 0.60 is not a fast pull")
            check(!step(0.70).pressed,"a pop then 0.70: dwell starts at the threshold like before")
            check(step(0.70).pressed,"and fires on the next observation, as without fast pull")
        }}}
    }
    static func main() {
        airlockFastPull()
        for hand in 0...1 {for scale:Float in [0.7,1,1.4] {for hz in [60,90,120] {
            var detector=KleptonPewPew(),time=1.0
            let dt=1/Double(hz)
            func step(_ curl:Float,_ thumb:Bool=true,_ support:Bool=true)->KleptonPewPew.Output {
                time+=dt;return detector.update(sample(curl,scale:scale,hand:hand,thumbUp:thumb,support:support),side:hand,scale:scale,observedAt:time,now:time,context:1)
            }
            for _ in 0..<6 {check(!step(1).pressed,"starting with a curled index cannot fire")}
            for _ in 0..<6 {check(!step(0).pressed,"pointing arms without shooting")}
            for _ in 0..<12 {
                check(!step(0).pressed,"straight index releases immediately")
                check(!step(1).pressed,"a single closing sample is not a press")
                check(step(1).pressed,"next fresh sample supports rapid deliberate firing")
                check(step(1).pressed,"holding the finger supports automatic weapons")
            }
            check(!step(1,false).pressed,"thumb-index pinching cannot fire the gun")
            for _ in 0..<5 {check(!step(1).pressed,"thumb recovery while index stays curled cannot re-fire")}
            for _ in 0..<6 {_=step(0)}
            _=step(1);check(step(1).pressed,"fresh open/close rearms")
            check(!step(1,true,false).pressed,"opening support fingers releases gun intent")
            for _ in 0..<6 {_=step(0)}
            time+=dt
            let closed=sample(1,scale:scale,hand:hand)
            check(!detector.update(closed,side:hand,scale:scale,observedAt:time,now:time,context:1).pressed,"close begins dwell")
            check(!detector.update(closed,side:hand,scale:scale,observedAt:time,now:time+dt,context:1).pressed,"duplicate render cannot manufacture dwell")
            time+=dt*2
            check(detector.update(closed,side:hand,scale:scale,observedAt:time,now:time,context:1).pressed,"fresh observed close completes dwell")
            time+=dt
            check(!detector.update(closed,side:hand,scale:scale,observedAt:time,now:time,context:2).pressed,"room/role context change releases firing")
            check(!detector.update(closed,side:hand,scale:scale,observedAt:time,now:time+0.11,context:2).pressed,"stale hand cannot hold fire")
            var lost=closed;lost.tracked=false
            check(!detector.update(lost,side:hand,scale:scale,observedAt:time+0.12,now:time+0.12,context:2).pressed,"whole-hand loss releases firing")
            var missing=closed;missing.thumbKnuckle=nil
            check(!detector.update(missing,side:hand,scale:scale,observedAt:time+0.13,now:time+0.13,context:2).pressed,"missing thumb geometry cannot fire")
            var raw=KleptonGestureOutput();raw.opticalFireMode=true;raw.opticalFire=true
            check(raw.trigger==0 && raw.rawButtons(hand:hand)&0x00c00000==0x00c00000,"gun channel is independent of selection trigger")
        }}}
        articulation()
        if !failures.isEmpty {print("\(n) checks; failures: \(failures)");exit(1)}
        print("\(n) Pew pew checks passed across both hands, three sizes and 60/90/120 Hz; physical firing still requires testing.")
    }
}
