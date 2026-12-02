// Run with an evidence-only same-file extension exposing normalized(_:at:).
// The production source prefix remains byte-identical; no test hook ships.
import Foundation
import CryptoKit
import simd
@main enum SupportNormalizationTests {
 static func main() {
  var data=Data(),steps=0,newChecks=0
  func put<T>(_ value:T){var x=value;withUnsafeBytes(of:&x){data.append(contentsOf:$0)}}
  func point(_ p:SIMD3<Float>?){put(UInt8(p == nil ? 0:1));if let p {put(p.x.bitPattern);put(p.y.bitPattern);put(p.z.bitPattern)}}
  for hand in 0...1 {for mode in [KleptonHandTriggerMode.pinch,.indexCurl] {for scale:Float in [0.7,1,1.4] {
   var mapper=KleptonHandGestures(triggerMode:mode),normalizer=KleptonHandGestures(triggerMode:mode)
   for n in 0..<800 {
    let t=Double(n)*0.011+1,origin=SIMD3<Float>(0.23,-0.18,0.31)
    func p(_ v:SIMD3<Float>)->SIMD3<Float>{origin+SIMD3(hand==0 ? v.x:-v.x,v.y,v.z)*scale}
    let bases=[SIMD3<Float>(-0.035,0.07,0),SIMD3<Float>(-0.012,0.08,0),SIMD3<Float>(0.012,0.075,0),SIMD3<Float>(0.035,0.065,0)]
    var s=KleptonHandSample(tracked:n%73 != 0,wrist:p(.zero),thumb:p(SIMD3(-0.08,0.025,0)),thumbBase:p(SIMD3(-0.03,0.015,0)),thumbKnuckle:p(SIMD3(-0.055,0.02,0)),indexMiddle:p(SIMD3(-0.035,0.10,0)),indexDistal:p(SIMD3(-0.035,0.12,0)),fingers:bases.enumerated().map{i,b in .init(base:p(b*0.5),knuckle:p(b),tip:p(b+SIMD3(0,n%100<50 ? 0.02:0.07,0)))})
    s.trackedJointMask=n%7==0 ? nil:KleptonHandJoints.mask & ~(1<<UInt32(11+n%15))
    if n%100>=65 {s.thumb=s.fingers[(n/100)%4].tip}
    if n%47==0 {s.fingers[2].tip=nil}
    if n%89==0 {s.wrist=nil}
    #if SUPPORT_V2
    for i in 0..<4 {s.fingers[i].middle=n%13==0 ? nil:p(bases[i]+SIMD3(0.001,0.02,0.013));s.fingers[i].distal=n%17==0 ? SIMD3(.nan,0,0):p(bases[i]+SIMD3(0.002,0.03,0.022))}
    #endif
    let normalized=normalizer.supportTestNormalized(s,at:t),o=mapper.update(s,hand:hand,at:t)
    point(normalized.wrist);point(normalized.thumb);point(normalized.thumbBase);point(normalized.thumbKnuckle);point(normalized.indexMiddle);point(normalized.indexDistal)
    for f in normalized.fingers {point(f.base);point(f.knuckle);point(f.tip)}
    put(normalizer.handScale.bitPattern);put(mapper.handScale.bitPattern);put(o.trigger.bitPattern);put(o.grip.bitPattern);put(o.stick.x.bitPattern);put(o.stick.y.bitPattern);put(o.rawButtons(hand:hand));put(o.rawTouches(hand:hand));put(UInt8(o.triggerClosing ? 1:0));data.append(contentsOf:o.triggerDiagnostic.rawValue.utf8);data.append(0)
    #if SUPPORT_V2
    precondition(normalized.trackedJointMask==s.trackedJointMask)
    let start=s.wrist ?? .zero
    for i in 0..<4 {for pair in [(s.fingers[i].middle,normalized.fingers[i].middle),(s.fingers[i].distal,normalized.fingers[i].distal)] {
     newChecks+=1
     if let input=pair.0,input.x.isFinite,input.y.isFinite,input.z.isFinite {
      let expected=(input-start)/normalizer.handScale,got=pair.1!
      precondition(expected.x.bitPattern==got.x.bitPattern && expected.y.bitPattern==got.y.bitPattern && expected.z.bitPattern==got.z.bitPattern)
     }else {precondition(pair.1==nil)}
    }}
    #endif
    steps+=1
   }
  }}}
  let hash=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
  print("{\"legacy_sha256\":\"\(hash)\",\"mapper_steps\":\(steps),\"new_point_checks\":\(newChecks)}")
 }
}
