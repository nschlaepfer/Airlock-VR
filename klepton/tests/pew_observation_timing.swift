import Foundation
import simd
@main enum ObservationTimingTests {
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
  var cases=0,failures=0
  for hand in 0...1 {for hz in [60,90,120] {for lag in [0.0,0.02,0.04,0.08] {for fault in 0...2 {
   var detector=KleptonPewPew(),time=1.0
   let dt=1/Double(hz)
   func step(_ handPose:KleptonHandSample)->KleptonPewPew.Output {
    time+=dt;return detector.update(handPose,side:hand,scale:1,observedAt:time,now:time+lag,context:1)
   }
   let neutral=pose(hand:hand),pulled=pose(pip:45,dip:20,hand:hand)
   for _ in 0..<12 {_=step(neutral)}
   var rejected=neutral
   if fault==0 {rejected.thumb=rejected.fingers[0].tip}
   else if fault==1 {rejected=pose(hand:hand,support:false)}
   else {rejected=pose(pip:45,dip:20,hand:hand,thumbApproach:0.025)}
   let bad=step(rejected)
   precondition(!bad.pressed && !bad.posture)
   // Fresh observed neutral lasts at least the documented30ms before a pull.
   // Transport delay is within the100ms accepted freshness contract.
   for _ in 0..<Int(ceil(0.03/dt))+1 {_=step(neutral)}
   _=step(pulled);let fire=step(pulled)
   cases+=1
   if !fire.pressed {failures+=1;print("missed hand=\(hand) hz=\(hz) lag=\(lag) fault=\(fault) reason=\(fire.reason.rawValue)")}
   // Posture recovery while the index stays bent must never re-fire.
   _=step(rejected)
   for _ in 0..<24 {precondition(!step(pulled).pressed)}
   _=step(rejected);time+=dt
   let singleNeutral=time
   _=detector.update(neutral,side:hand,scale:1,observedAt:singleNeutral,now:time+lag,context:1)
   for _ in 0..<3 {
    time+=dt
    precondition(!detector.update(neutral,side:hand,scale:1,observedAt:singleNeutral,now:time+lag,context:1).pressed)
   }
   for _ in 0..<6 {precondition(!step(pulled).pressed)}
   // A fresh external context reset still fences observations that predate it.
   detector.reset(at:time+lag)
   for _ in 0..<Int(ceil((lag+0.05)/dt)) {precondition(!step(pulled).pressed)}
  }}}}
  print("\(cases) observation-timing scenarios; \(failures) missed eligible pulls; external-reset closed recovery stayed neutral.")
  if failures>0 {exit(1)}
 }
}
