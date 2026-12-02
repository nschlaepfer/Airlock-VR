import Foundation
import CryptoKit
@main enum RecorderLifecycleParity {
 typealias Capture=KleptonPewTraceCapture
 final class Gate:@unchecked Sendable {let entered=DispatchSemaphore(value:0),release=DispatchSemaphore(value:0);func pause(){entered.signal();release.wait()}}
 static func main()throws {
  let root=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  let owner=UUID(),identity=KleptonPewTrace.Identity(sourceSHA256:String(repeating:"1",count:64),settingsSHA256:String(repeating:"2",count:64),build:"synthetic_recorder_parity")
  for scenario in ["ordinary","backpressure","foreign","sync_failure"] {
   let gate=Gate();var limits=Capture.Limits();if scenario=="backpressure"{limits.pendingOperations=1}
   let hooks=Capture.IOHooks(beforeOpen:gate.pause,synchronize:{file in if scenario=="sync_failure"{throw CocoaError(.fileWriteUnknown)};try file.synchronize()})
   #if LIFECYCLE_NEW
   let capture=Capture(directory:root.appendingPathComponent(scenario),limits:limits,clock:{1000},ioHooks:hooks,lifecycle:{_ in})
   #else
   let capture=Capture(directory:root.appendingPathComponent(scenario),limits:limits,clock:{1000},ioHooks:hooks)
   #endif
   var model=KleptonPewPew();let initial=model.traceState()
   try capture.arm(identity:identity);precondition(capture.beginIfReady(owner:owner,initialStates:[initial,initial],gameReady:true));precondition(gate.entered.wait(timeout:.now()+3) == .success)
   var accepted=[UInt64]()
   for i in 0..<4 {
    let sample=KleptonHandSample(),time=Double(i+1)*0.0123
    let output=model.update(sample,side:0,scale:1,observedAt:time,now:time+0.03,context:3)
    let sourceOwner=scenario=="foreign" && i==2 ? UUID():owner
    if let token=capture.recordUpdate(owner:sourceOwner,hand:0,sample:sample,side:0,scale:1,observedAt:time,now:time+0.03,context:3,output:output,after:model.traceState()){accepted.append(token.sequence)}
   }
   _=capture.finish(waitTimeout:0);gate.release.signal();precondition(capture.finish(waitTimeout:2))
   let data=try Data(contentsOf:capture.lastSavedURL!),hash=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
   print("\(scenario) \(accepted.map(String.init).joined(separator:",")) \(data.count) \(hash) \(capture.lastSavedURL!.pathExtension)")
  }
 }
}
