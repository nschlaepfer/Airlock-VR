import Foundation
import simd
@main enum SupportTraceV2Tests {
 static var checks=0
 static func check(_ value:Bool,_ reason:String){checks+=1;if !value {fatalError(reason)}}
 static func roundtrip(_ s:KleptonHandSample)throws->KleptonHandSample {
  try JSONDecoder().decode(KleptonPewTrace.Sample.self,from:JSONEncoder().encode(KleptonPewTrace.Sample(s))).value()
 }
 static func equal(_ a:SIMD3<Float>?,_ b:SIMD3<Float>?)->Bool {
  guard let a,let b else{return a==nil && b==nil};return a.x.bitPattern==b.x.bitPattern && a.y.bitPattern==b.y.bitPattern && a.z.bitPattern==b.z.bitPattern
 }
 static func main()throws {
  var raw=[Float](repeating:0,count:182)
  for slot in 1..<26 {let i=slot*7;raw[i]=Float(slot)*0.002;raw[i+1]=Float(slot)*0.003;raw[i+2]=Float(slot)*0.004;raw[i+6]=1}
  let joints=KleptonHandJoints(poses:raw,valid:KleptonHandJoints.mask,tracked:KleptonHandJoints.mask)
  let sample=KleptonHandSample(joints:joints)
  for (i,slot) in [6,11,16,21].enumerated() {
   check(equal(sample.fingers[i].base,joints.point(slot)),"existing base unchanged")
   check(equal(sample.fingers[i].knuckle,joints.point(slot+1)),"existing MCP unchanged")
   check(equal(sample.fingers[i].tip,joints.point(slot+4)),"existing tip unchanged")
   check(equal(sample.fingers[i].middle,joints.point(slot+2)),"PIP extracted from exact slot")
   check(equal(sample.fingers[i].distal,joints.point(slot+3)),"DIP extracted from exact slot")
  }
  check(sample.trackedJointMask==joints.tracked,"same-frame confidence copied")
  check(equal(sample.indexMiddle,joints.point(8)) && equal(sample.indexDistal,joints.point(9)),"index aliases unchanged")
  for bit in [13,14,18,19,23,24] {
   let inferred=KleptonHandSample(joints:.init(poses:raw,valid:KleptonHandJoints.mask,tracked:KleptonHandJoints.mask & ~(1<<bit)))
   let decoded=try roundtrip(inferred),finger=(bit-6)/5,middle=(bit-6)%5==2
   check((middle ? decoded.fingers[finger].middle:decoded.fingers[finger].distal) != nil,"finite inferred point retained")
   check(decoded.trackedJointMask==inferred.trackedJointMask && decoded.trackedJointMask! & (1<<bit)==0,"inference remains distinct from confidence")
   let missing=KleptonHandSample(joints:.init(poses:raw,valid:KleptonHandJoints.mask & ~(1<<bit),tracked:KleptonHandJoints.mask))
   let absent=try roundtrip(missing)
   check((middle ? absent.fingers[finger].middle:absent.fingers[finger].distal)==nil,"invalid point stays absent")
   check(absent.trackedJointMask! & (1<<bit)==0,"invalid point never has confidence")
  }
  for mask:UInt32? in [nil,0,KleptonHandJoints.mask,UInt32.max] {
   var s=sample;s.trackedJointMask=mask
   let copy=try roundtrip(s);check(copy.trackedJointMask==mask,"nil/zero/full/opaque masks not substituted")
  }
  let words:[UInt32]=[0,0x80000000,0x7fc01234,0xffc05678,0x7f800000,0xff800000,1,0x80000001,0x3f123456]
  for word in words {
   var s=sample;for i in 0..<4 {s.fingers[i].middle=SIMD3(Float(bitPattern:word),Float(bitPattern:word^0x80000000),Float(bitPattern:word));s.fingers[i].distal=s.fingers[i].middle}
   // Distinct index aliases must not be silently reconciled with new points.
   s.indexMiddle=SIMD3(1,2,3);s.indexDistal=SIMD3(4,5,6)
   let copy=try roundtrip(s)
   for i in 0..<4 {check(equal(copy.fingers[i].middle,s.fingers[i].middle) && equal(copy.fingers[i].distal,s.fingers[i].distal),"new points preserve every bit")}
   check(equal(copy.indexMiddle,s.indexMiddle) && equal(copy.indexDistal,s.indexDistal),"index aliases stay independent")
  }
  var model=KleptonPewPew();let initial=model.traceState();let empty=KleptonHandSample()
  let output=model.update(empty,side:1,scale:1,observedAt:1,now:1,context:0x123)
  let identity=KleptonPewTrace.Identity(sourceSHA256:String(repeating:"a",count:64),settingsSHA256:String(repeating:"b",count:64),build:"synthetic_v2")
  let records:[KleptonPewTrace.Record]=[.header(.init(identity:identity,initialStates:[initial,initial])),.operation(.update(sequence:1,hand:1,sample:empty,side:1,scale:1,observedAt:1,now:1,context:0x123,output:output,after:model.traceState())),.footer(.init(lastSequence:1,operationCount:1,droppedOperations:0,complete:true,reason:"fixture"))]
  func encode(_ rows:[KleptonPewTrace.Record])throws->Data {var data=Data();for row in rows {data.append(try JSONEncoder().encode(row));data.append(10)};return data}
  let valid=try encode(records);check(KleptonPewTrace.replay(try KleptonPewTrace.decodeJSONLines(valid),expectedIdentity:identity).parity,"explicit null v2 observation replays")
  var mismatch=identity;mismatch.sourceSHA256=String(repeating:"c",count:64);check(!KleptonPewTrace.replay(records,expectedIdentity:mismatch).complete,"source mismatch rejected")
  mismatch=identity;mismatch.settingsSHA256=String(repeating:"d",count:64);check(!KleptonPewTrace.replay(records,expectedIdentity:mismatch).complete,"settings mismatch rejected")
  func mutate(_ index:Int,_ body:Bool,_ change:(inout [String:Any])->Void)throws->Data {
   var lines=String(data:valid,encoding:.utf8)!.split(separator:"\n").map(String.init)
   var env=try JSONSerialization.jsonObject(with:Data(lines[index].utf8)) as! [String:Any]
   if body {var value=try JSONSerialization.jsonObject(with:Data(base64Encoded:env["value"] as! String)!) as! [String:Any];change(&value);let data=try JSONSerialization.data(withJSONObject:value,options:.sortedKeys);env["value"]=data.base64EncodedString();env["sha256"]=KleptonPewTrace.sha256(data)}else{change(&env)}
   lines[index]=String(data:try JSONSerialization.data(withJSONObject:env),encoding:.utf8)!;return Data((lines.joined(separator:"\n")+"\n").utf8)
  }
  func refuse(_ data:Data,_ why:String){do{_=try KleptonPewTrace.decodeJSONLines(data);check(false,why)}catch{check(true,why)}}
  for version in [0,1,3] {refuse(try mutate(1,false){$0["schema"]=version},"mixed or unknown outer version refused")}
  refuse(try mutate(0,false){$0.removeValue(forKey:"schema")},"omitted envelope schema refused")
  refuse(try mutate(0,false){$0["newField"]=1},"unknown envelope field refused")
  for key in ["inputSchema","origin","clockDomain"] {refuse(try mutate(0,true){$0.removeValue(forKey:key)},"omitted mandatory header field refused")}
  refuse(try mutate(0,true){$0["inputSchema"]="unknown"},"wrong header input schema refused")
  refuse(try mutate(0,true){$0["newField"]=1},"unknown header field refused")
  for variant in 0..<10 {
   let bad=try mutate(1,true){record in
    var update=record["update"] as! [String:Any];var sample=update["sample"] as! [String:Any]
    if variant==0 {sample.removeValue(forKey:"inputSchema")}
    else if variant==1 {sample["inputSchema"]="unknown"}
    else if variant==2 {sample["newField"]=1}
    else {var fingers=sample["fingers"] as! [[String:Any]]
     if variant==3 {fingers[1].removeValue(forKey:"middle")}
     if variant==4 {fingers[2].removeValue(forKey:"distal")}
     if variant==5 {fingers[3]["middle"]=[]}
     if variant==6 {fingers[1]["distal"]=["x":"0","y":"00000000","z":"00000000"]}
     if variant==7 {fingers[2]["pip"]=NSNull()}
     if variant==8 {fingers[1]["middle"]=["x":"00000000","y":"00000000","z":"00000000","extra":"00000000"]}
     if variant==9 {fingers[1]["distal"]=["x":"00000000","y":"00000000"]}
     sample["fingers"]=fingers}
    update["sample"]=sample;record["update"]=update
   };refuse(bad,"malformed/unknown/omitted v2 observation refused")
  }
  // Finger optional absence is encoded as explicit null under v2, not omitted.
  let boxed=try JSONSerialization.jsonObject(with:JSONEncoder().encode(KleptonPewTrace.Sample(empty))) as! [String:Any]
  for finger in boxed["fingers"] as! [[String:Any]] {check(finger["middle"] is NSNull && finger["distal"] is NSNull,"new point nulls explicit")}
  print("\(checks) strict support-observation v2 checks; no capture enablement or physical acceptance.")
 }
}
