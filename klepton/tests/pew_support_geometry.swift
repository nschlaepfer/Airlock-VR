// Compile with KL_PEW_SUPPORT_TESTING and the production HandJoints,
// HandGestures, PewPew and FireDeliveryPolicy sources. Argument: generated
// klvr_hand_ref.inc from ValveSoftware/steamvr_unity_plugin (BSD-3-Clause).
// Fixtures consume independent reference anatomy and actual mapper/recognizer/
// publication policy; they do not establish headset accuracy or shot success.
import Foundation
import simd
struct Anatomy {
    static let parents=[-1,0,1,2,3,4,1,6,7,8,9,1,11,12,13,14,1,16,17,18,19,1,21,22,23,24,0,0,0,0,0]
    let open:[[[Float]]],fist:[[[Float]]]
    init(_ path:String)throws {
        let source=try String(contentsOfFile:path,encoding:.utf8)
        func read(_ name:String)throws->[[[Float]]] {
            let marker="kRef\(name)[2][31][7] = {"
            guard let start=source.range(of:marker),let end=source.range(of:"};",range:start.upperBound..<source.endIndex) else{throw CocoaError(.coderInvalidValue)}
            let regex=try NSRegularExpression(pattern:#"[-+]?[0-9]*\.?[0-9]+(?:[eE][-+]?[0-9]+)?(?=f)"#)
            let rows=String(source[start.upperBound..<end.lowerBound]).components(separatedBy:"\n").compactMap{line->[Float]? in
                let m=regex.matches(in:line,range:NSRange(line.startIndex...,in:line));if m.isEmpty{return nil};precondition(m.count==7)
                return m.map{Float(String(line[Range($0.range,in:line)!]))!}
            };precondition(rows.count==62);return [Array(rows[..<31]),Array(rows[31...])]
        }
        open=try read("Open");fist=try read("Fist")
    }
    func points(_ hand:Int,index:Float,supportMCP:Float=1,supportIP:Float=1,thumbRoot:Float=0,thumbOther:Float=0,fingerScale:Float=1)->[SIMD3<Float>] {
        var p=[SIMD3<Float>](repeating:.zero,count:31),q=[simd_quatf](repeating:simd_quatf(angle:0,axis:SIMD3(1,0,0)),count:31)
        for i in 0..<31 {
            let t:Float
            if i==2 {t=thumbRoot}
            else if (3...5).contains(i){t=thumbOther}
            else if (6...10).contains(i){t=index}
            else if [12,17,22].contains(i){t=supportMCP}
            else if [13,14,15,18,19,20,23,24,25].contains(i){t=supportIP}
            else if [11,16,21].contains(i){t=1}
            else {t=0}
            let a=open[hand][i],b=fist[hand][i]
            var local=SIMD3(a[0],a[1],a[2])*(1-t)+SIMD3(b[0],b[1],b[2])*t
            if [8,9,10,13,14,15,18,19,20,23,24,25].contains(i){local*=fingerScale}
            let rot=simd_slerp(simd_quatf(vector:SIMD4(a[3],a[4],a[5],a[6])),simd_quatf(vector:SIMD4(b[3],b[4],b[5],b[6])),t)
            let parent=Self.parents[i]
            if parent<0 {p[i]=local;q[i]=rot}else{p[i]=p[parent]+q[parent].act(local);q[i]=q[parent]*rot}
        }
        return p
    }
    func sample(_ hand:Int,index:Float,supportMCP:Float=1,supportIP:Float=1,thumbRoot:Float=0,thumbOther:Float=0,fingerScale:Float=1,rotation:Float=0)->KleptonHandSample {
        let p=points(hand,index:index,supportMCP:supportMCP,supportIP:supportIP,thumbRoot:thumbRoot,thumbOther:thumbOther,fingerScale:fingerScale)
        let rot=simd_quatf(angle:rotation,axis:simd_normalize(SIMD3<Float>(1,2,3)))
        var raw=[Float](repeating:0,count:182)
        for i in 1..<26 {let v=rot.act(p[i])+SIMD3<Float>(0.2,0.4,-0.3);raw.replaceSubrange(i*7..<(i*7+7),with:[v.x,v.y,v.z,0,0,0,1])}
        return KleptonHandSample(joints:.init(poses:raw,valid:KleptonHandJoints.mask,tracked:KleptonHandJoints.mask))
    }
}
struct Frame {
    var gate:Int,band:Int,reset:Bool,posture:Bool,recognized:Bool,published:Bool,competing:Int,scale:Float,solo:Bool
}
struct Caller {
    var stream=KleptonHandGestureStream(triggerMode:.pinch),pew=KleptonPewPew(),solo=KleptonPewPew()
    mutating func step(_ sample:KleptonHandSample,_ hand:Int,_ time:Double)->Frame {
        var input=stream.update(sample,hand:hand,observedAt:time,now:time,poseTracked:true,slideAction:.init(available:false,epoch:1))
        let fire=pew.update(sample,side:hand,scale:stream.handScale,observedAt:time,now:time,context:1)
        let independent=solo.update(sample,side:hand,scale:stream.handScale,observedAt:time,now:time,context:1)
        // Actual Controllers gun-over-stick arbitration on the weapon hand.
        if fire.posture {stream.disarmStick();input.stick = .zero;input.stickTouched=false;input.stickClick=false}
        let d=KleptonFireDeliveryPolicy.evaluate(fire:fire,controls:input,enabled:true,poseReady:stream.hasCurrentPose,blocked:false,reserved:false,interrupted:false)
        let reset=d.invalidateHistory && (fire.posture || fire.gate != .neutral)
        if reset {pew.reset(at:time)}
        return .init(gate:fire.gate.rawValue,band:fire.indexBand,reset:reset,posture:fire.posture,recognized:fire.pressed,published:d.opticalFire,
            competing:(input.primary ? 1:0)|(input.secondary ? 2:0)|(input.menu ? 4:0)|(input.trigger>=0.75 ? 8:0)|(input.stickTouched ? 16:0)|(input.stickClick ? 32:0),scale:stream.handScale,solo:independent.pressed)
    }
}

@main enum PewSupportGeometryTests {
 static var checks=0,failures=0
 static func check(_ x:Bool,_ why:String) {checks+=1;if !x {failures+=1;fputs("FAIL: \(why)\n",stderr)}}
 static func sample(_ points:[SIMD3<Float>],scale:Float=1,rotation:Float=0,valid:UInt32=KleptonHandJoints.mask,tracked:UInt32=KleptonHandJoints.mask)->KleptonHandSample {
  let q=simd_quatf(angle:rotation,axis:simd_normalize(SIMD3<Float>(1,2,3)));var raw=[Float](repeating:0,count:182)
  for i in 1..<26 {let p=q.act(points[i]*scale)+SIMD3<Float>(0.2,0.4,-0.3);raw.replaceSubrange(i*7..<(i*7+7),with:[p.x,p.y,p.z,0,0,0,1])}
  return KleptonHandSample(joints:.init(poses:raw,valid:valid,tracked:tracked))
 }
 static func emit(_ row:[String:Any]) {guard ProcessInfo.processInfo.environment["PEW_SUPPORT_DUMP"]=="1" else{return};print(String(data:try! JSONSerialization.data(withJSONObject:row,options:.sortedKeys),encoding:.utf8)!)}
 static func projectionTests() {
  for hand in 0...1 {for scale:Float in [0.75,1,1.3] {for rotation:Float in [0,0.7,2.4] {
   let q=simd_quatf(angle:rotation,axis:simd_normalize(SIMD3<Float>(1,2,3)))
   func world(_ p:SIMD3<Float>)->SIMD3<Float> {q.act(SIMD3(p.x*(hand==0 ? -1:1),p.y,p.z)*scale)+SIMD3(0.2,0.4,-0.3)}
   for (name,headings,sagittal,expected) in [("open",[Float(0),0,0],false,false),("planar_s",[30,110,120],false,false),("planar_reversal",[0,179,179],false,false),("inward",[0,75,150],true,true),("backward_pip",[0,-60,60],true,false),("backward_dip",[0,80,40],true,false)] {
    for perturb:Float in sagittal ? [0]:[-0.0001,0,0.0001] {
     var h=KleptonHandSample();h.tracked=true;h.trackedJointMask=KleptonHandJoints.mask;h.wrist=world(.zero)
     h.fingers[0].knuckle=world(SIMD3(0.03,0.06,0));h.fingers[3].knuckle=world(SIMD3(-0.03,0.06,0))
     func segment(_ degrees:Float)->SIMD3<Float> {let r=degrees * Float.pi/180;return (sagittal ? SIMD3(0,cos(r),sin(r)):SIMD3(sin(r),cos(r),0))*0.025}
     let base=SIMD3<Float>(0,0.025,0),mcp=SIMD3<Float>(0,0.06,0)
     let pip=mcp+segment(headings[0])+SIMD3(0,0,perturb),dip=pip+segment(headings[1])-SIMD3(0,0,perturb),tip=dip+segment(headings[2])+SIMD3(0,0,perturb)
     h.fingers[1] = .init(base:world(base),knuckle:world(mcp),tip:world(tip),middle:world(pip),distal:world(dip))
     let result=klPewSupportQualifiesForTesting(h,side:hand,scale:scale,finger:1)
     
     check(result==expected,"raw3D \(name) support distinguishes inward flexion from planar/reversed/mixed-sign bends under world transforms")
    }
   }
  }}}
 }
 static func transitionTests(_ a:Anatomy) {
  for hand in 0...1 {
   var model=KleptonPewPew(),now=1.0
   func pose(_ index:Float,partial:Bool=false,inferred:Bool=false)->KleptonHandSample {
    var s=a.sample(hand,index:index,supportMCP:0,supportIP:0.75,rotation:0.7)
    if partial {s.indexDistal=nil;s.trackedJointMask! &= ~(1<<9)}
    if inferred {s.trackedJointMask! &= ~((1<<13)|(1<<18))}
    return s
   }
   func step(_ s:KleptonHandSample,context:UInt64=1)->KleptonPewPew.Output {
    now+=1/90;return model.update(s,side:hand,scale:1,observedAt:now,now:now,context:context)
   }
   for _ in 0..<8 {check(!step(pose(0)).pressed,"new angular support still needs neutral before firing")}
   check(model.traceState().armed && model.traceState().partialQualified,"complete neutral can qualify existing partial-index route")
   _=step(pose(0.7,partial:true));let partial=step(pose(0.7,partial:true))
   check(partial.pressed,"new support evidence works with already-qualified partial index without synthesizing DIP")
   let lost=step(pose(0.7,inferred:true))
   check(!lost.pressed && lost.gate == .support,"loss of two required support chains removes only new fallback support")
   for _ in 0..<8 {check(!step(pose(0.7)).pressed,"confidence recovery while index closed cannot rearm or refire")}
   for _ in 0..<8 {check(!step(pose(0)).pressed,"fresh neutral recovery remains nonfiring")}
   _=step(pose(0.5));let pressed=step(pose(0.5));check(pressed.pressed,"deliberate pull works after normal neutral recovery")
   for controls in [KleptonGestureOutput(trigger:1),.init(primary:true),.init(secondary:true),.init(menu:true),.init(stickTouched:true),.init(stickClick:true)] {
    let d=KleptonFireDeliveryPolicy.evaluate(fire:pressed,controls:controls,enabled:true,poseReady:true,blocked:false,reserved:false,interrupted:false)
    check(!d.opticalFire && d.invalidateHistory,"qualified support does not bypass post-arbitration held use/eject/slide/menu/stick")
   }
   for flags in [(false,true,false,false,false),(true,false,false,false,false),(true,true,true,false,false),(true,true,false,true,false),(true,true,false,false,true)] {
    let d=KleptonFireDeliveryPolicy.evaluate(fire:pressed,controls:.init(),enabled:flags.0,poseReady:flags.1,blocked:flags.2,reserved:flags.3,interrupted:flags.4)
    check(!d.opticalFire && d.invalidateHistory,"disabled/pose/room/teleport/epoch interruption stays authoritative")
   }
   check(!step(pose(0.5),context:2).pressed,"context change does not inherit armed support state")
   for _ in 0..<6 {check(!step(pose(0.5),context:2).pressed,"closed context recovery never fires")}
   var input=pose(0);input.tracked=false
   for f in 1...3 {check(!klPewSupportQualifiesForTesting(input,side:hand,scale:1,finger:f),"untracked anchor grants no angular evidence")}
   let full=pose(0)
   for f in 1...3 {check(!klPewSupportQualifiesForTesting(full,side:1-hand,scale:1,finger:f),"opposite chirality refuses inward support classification")}
  }
 }
 static func main()throws {
  let a=try Anatomy(CommandLine.arguments[1])
  for hand in 0...1 {for scale:Float in [0.75,1,1.3] {for rotation:Float in [0,0.7,2.4] {
   func run(_ name:String,_ policy:String,_ transform:(inout [SIMD3<Float>],Int)->Void = {_,_ in},mcp:Float=0,ip:Float=0.75,length:Float=1,valid:UInt32=KleptonHandJoints.mask,tracked:UInt32=KleptonHandJoints.mask,unknown:Bool=false) {
    var c=Caller(),edges=0,last=false,resets=0,support=0,pressFrames=[Int](),competitors=0
    for n in 0..<30 {
     let index:Float=n<8 || (16..<20).contains(n) ? 0:0.5
     var p=a.points(hand,index:index,supportMCP:mcp,supportIP:ip,fingerScale:length);transform(&p,n)
     var s=sample(p,scale:scale,rotation:rotation,valid:valid,tracked:tracked);if unknown{s.trackedJointMask=nil}
     let f=c.step(s,hand,1+Double(n)/90);if f.published && !last {edges+=1};last=f.published;if f.published{pressFrames.append(n)};resets+=f.reset ? 1:0;support+=f.gate==10 ? 1:0;competitors |= f.competing
    }
    emit(["name":name,"policy":policy,"hand":hand,"scale":scale,"rotation":rotation,"edges":edges,"support_rejections":support,"hard_resets":resets,"pressed_frames":pressFrames,"competitor_mask":competitors])
    if policy=="legacy" {check(edges==2,"legacy accepted pose preserved")}
    if name=="thumb_middle_contact" {check(competitors & 2 != 0 && edges==0,"actual mapper holds thumb-middle action without optical firing")}
    if name=="thumb_ring_contact" {check(competitors & 1 != 0 && edges==0,"actual mapper holds thumb-ring action without optical firing")}
    if policy=="thumb_history" {
     check(!pressFrames.contains(where:{(8..<16).contains($0)}),"inward thumb motion during first closing is rejected")
     check(edges==1 && pressFrames.first.map{$0>=20} == true,"new neutral reach only permits the later deliberate pull")
    }
    if policy=="add" {check(edges==2,"angular witness must produce two deliberate pulls after unchanged neutral/dwell")}
   }
   run("reference_hook","add")
   run("reference_fist_support","legacy",mcp:1,ip:1)
   run("long_hook","add",length:1.15)
   run("short_hook","add",length:0.85)
   run("all_open","no_add",mcp:0,ip:0)
   run("mcp_only_fold","no_add",mcp:1,ip:0)
   run("backward_ip","no_add",mcp:0,ip:-0.75)
   run("splay","no_add",{p,_ in
      let n=simd_normalize(simd_cross(p[7]-p[1],p[22]-p[1]))
      for (j,b) in [11,16,21].enumerated(){let q=simd_quatf(angle:Float(j-1)*0.8,axis:n);for k in (b+2)...(b+4){p[k]=p[b+1]+q.act(p[k]-p[b+1])}}
   },mcp:0,ip:0)
   run("one_finger_double_count","no_add",{p,_ in
      let open=a.points(hand,index:0,supportMCP:0,supportIP:0)
      for b in [16,21] {for k in b...(b+4){p[k]=open[k]}}
   },mcp:1,ip:1)
   run("one_angle_only","no_add",{p,_ in
      let open=a.points(hand,index:0,supportMCP:0,supportIP:0)
      for b in [16,21] {for k in b...(b+4){p[k]=open[k]}}
   })
   run("one_distance_one_angle","add",{p,_ in
      let fist=a.points(hand,index:0,supportMCP:1,supportIP:1),open=a.points(hand,index:0,supportMCP:0,supportIP:0)
      for k in 11...15 {p[k]=fist[k]};for k in 21...25 {p[k]=open[k]}
   })
   for slot in [13,14,18,19] {
    // One unaffected angular finger + little open is insufficient when the
    // other middle/ring chain has missing or inferred evidence.
    let openLittle:(inout [SIMD3<Float>],Int)->Void={p,_ in let o=a.points(hand,index:0,supportMCP:0,supportIP:0);for k in 21...25{p[k]=o[k]}}
    run("missing_\(slot)","no_add",openLittle,valid:KleptonHandJoints.mask & ~(1<<slot))
    run("inferred_\(slot)","no_add",openLittle,tracked:KleptonHandJoints.mask & ~(1<<slot))
   }
   run("unknown_confidence","no_add",unknown:true)
   run("legacy_no_intermediates","legacy",mcp:1,ip:1,valid:KleptonHandJoints.mask & ~([13,14,18,19,23,24].reduce(UInt32(0)){$0 | (1<<$1)}),unknown:true)
   for slot in [1,7,22] {run("inferred_palm_\(slot)","no_add",tracked:KleptonHandJoints.mask & ~(1<<slot))}
   run("zero_chain","no_add",{p,_ in p[13]=p[12];p[18]=p[17];p[23]=p[22]})
   run("tiny_chain","no_add",{p,_ in for b in [11,16,21]{p[b+2]=p[b+1]+SIMD3<Float>(0.00001,0,0)}})
   run("implausible_chain","no_add",{p,_ in for b in [11,16,21]{p[b+2]=p[b+1]+SIMD3<Float>(0.15,0,0)}})
   run("nonfinite_chain","no_add",{p,_ in p[13].x = .nan;p[18].x = .nan;p[23].x = .nan})
   run("true_thumb_contact","no_add",{p,n in if n>=8 {let target=p[10];p[5]=target;p[3]=(p[2]+target)*0.5}})
   run("thumb_middle_contact","no_add",{p,n in if n>=8 {let target=p[15];p[5]=target;p[3]=(p[2]+target)*0.5}})
   run("thumb_ring_contact","no_add",{p,n in if n>=8 {let target=p[20];p[5]=target;p[3]=(p[2]+target)*0.5}})
   run("thumb_approach_held_history","thumb_history",{p,n in if n>=8 {let delta=(p[7]-p[5])*0.3;for k in 2...5 {p[k]+=delta}}})
   run("thumb_approach_legacy_history","thumb_history",{p,n in if n>=8 {let delta=(p[7]-p[5])*0.3;for k in 2...5 {p[k]+=delta}}},mcp:1,ip:1)
   run("thumb_approach_each_pull","no_add",{p,n in if n>=8 && !(16..<20).contains(n) {let delta=(p[7]-p[5])*0.3;for k in 2...5 {p[k]+=delta}}})
   // Whole-hand closing begins from open support, never a neutral gun posture.
   var grab=Caller(),grabEdges=0
   for n in 0..<40 {let t=min(Float(1),max(0,Float(n-8)/16));let p=a.points(hand,index:t,supportMCP:t,supportIP:t);let f=grab.step(sample(p,scale:scale,rotation:rotation),hand,2+Double(n)/90);if f.published{grabEdges+=1}}
   check(grabEdges==0,"closing a whole hand cannot establish neutral arming or infer a trigger")
   emit(["name":"whole_grab","policy":"no_add","hand":hand,"scale":scale,"rotation":rotation,"edges":grabEdges])
   // A newly accepted support shape still obeys loss/recovery and current action exclusions.
   var c=Caller();var time=3.0
   for _ in 0..<8 {time+=1/90;_=c.step(sample(a.points(hand,index:0,supportMCP:0,supportIP:0.75),scale:scale,rotation:rotation),hand,time)}
   let invalid=KleptonHandSample();time+=1/90;_=c.step(invalid,hand,time)
   for _ in 0..<8 {time+=1/90;let f=c.step(sample(a.points(hand,index:0.5,supportMCP:0,supportIP:0.75),scale:scale,rotation:rotation),hand,time);check(!f.published,"tracking recovery while closed cannot fire")}
  }}}
  // Direct fallback checks make its own contract visible even where old
  // distance behavior might already accept an unusual anatomical pose.
  for hand in 0...1 {for ip:Float in [0,-0.75] {
   let s=sample(a.points(hand,index:0,supportMCP:0,supportIP:ip))
   for f in 1...3 {check(!klPewSupportQualifiesForTesting(s,side:hand,scale:1,finger:f),"angular route rejects open/backward chains")}
  }}
  projectionTests();transitionTests(a)
  fputs("\(checks) support geometry/control checks; \(failures) failures. Synthetic reference geometry only.\n",stderr)
  if failures>0 {exit(1)}
 }
}
