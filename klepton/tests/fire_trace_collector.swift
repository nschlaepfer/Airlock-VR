import Foundation
import CryptoKit
@main enum FireCollectorTests {
 typealias C=KleptonFireTraceCollector
 typealias Capture=KleptonPewTraceCapture
 static var checks=0
 static func check(_ ok:Bool,_ why:String){checks+=1;if !ok{fatalError(why)}}
 static func wait(_ why:String,timeout:Double=4,_ predicate:()->Bool){let end=Date().addingTimeInterval(timeout);while !predicate(){if Date()>end{fatalError("timeout: "+why)};usleep(5000)};checks+=1}
 final class Gate:@unchecked Sendable {let entered=DispatchSemaphore(value:0),release=DispatchSemaphore(value:0);func pause(){entered.signal();release.wait()};func wait(){precondition(entered.wait(timeout:.now()+3) == .success)}}
 final class Native:@unchecked Sendable {
  final class State {let epoch:UInt64;var active=true,closed=false;var queue=[C.NativeEvent]();var reserved:UInt64=0,accepted:UInt64=0,dropped:UInt64=0,inflight:UInt64=0;init(_ epoch:UInt64){self.epoch=epoch}}
  let lock=NSLock();var current:State?,next:UInt64=0,beginCalls=0,stopCalls=0,closeCalls=0,readCalls=0
  var blockedStop=false,blockedStatus=false,blockedClose=false,refuseBegin=false,readError=false,badSnapshot=false
  var identity=C.NativeIdentity(encoderSchema:"klepton_fire_native_explicit_v1")
  func begin(_ binding:Capture.SessionIdentity)->UInt64?{lock.lock();defer{lock.unlock()};beginCalls+=1;guard !refuseBegin,current==nil || current!.closed else{return nil};next+=1;current=State(next);return next}
  func stop(_ e:UInt64)->Bool{lock.lock();defer{lock.unlock()};stopCalls+=1;guard !blockedStop,let s=current,s.epoch==e,!s.closed else{return false};s.active=false;return true}
  func status(_ e:UInt64)->C.StatusRead{lock.lock();defer{lock.unlock()};if blockedStatus{return .busy};guard let s=current,s.epoch==e else{return .failure(.wrongEpoch)};let q = !s.active && s.inflight==0,d=q && s.queue.isEmpty
   return .status(.init(schema:1,epoch:e,reserved:s.reserved,accepted:s.accepted,dropped:s.dropped,reservationDropped:0,inflight:s.inflight,queued:UInt64(s.queue.count),counterLimit:0,active:s.active,quiescent:q,drained:d,closed:s.closed))}
  func read(_ e:UInt64)->C.EventRead{lock.lock();defer{lock.unlock()};readCalls+=1;if readError{return .failure(.unavailable)};guard let s=current,s.epoch==e else{return .failure(.wrongEpoch)};return s.queue.isEmpty ? .empty:.event(s.queue.removeFirst())}
  func close(_ e:UInt64)->Bool{lock.lock();defer{lock.unlock()};guard !blockedClose,let s=current,s.epoch==e,!s.active,s.inflight==0,s.queue.isEmpty else{return false};closeCalls+=1;s.closed=true;return true}
  @discardableResult func emit(kind:UInt32=2,flags:UInt32=1,payload:Data?=nil)->Bool{lock.lock();defer{lock.unlock()};guard let s=current,s.active else{return false};s.reserved+=1;s.accepted+=1
   let json=payload ?? Data("{\"schema\":1,\"id\":\"\(s.reserved)\",\"kind\":\(kind),\"time_bits\":\"8000000000000000\"}".utf8)
   s.queue.append(.init(epoch:s.epoch,id:s.reserved,kind:kind,flags:flags,configGeneration:1,payload:json));return true}
  func failedConfig(){lock.lock();defer{lock.unlock()};guard let s=current,s.active else{return};s.reserved+=1;s.accepted+=1
   let metadata=C.NativeConfigMetadata(schema:1,flags:1,runtimeToken:7,lastEvaluationReferenceStatus:0,identityStatus:3,identityFlags:64,generation:1,lastEvaluationEpoch:0,lastEvaluationID:0,identityGeneration:1,runtimeInitialized:true)
   s.queue.append(.init(epoch:s.epoch,id:s.reserved,kind:3,flags:1,configGeneration:1,payload:Data("{\"schema\":1,\"identity_status\":3}".utf8),config:metadata))}
  func snapshot(_ e:UInt64)->UInt64{lock.lock();let refuse=badSnapshot;lock.unlock();if refuse{return 0};guard emit(kind:3) else{return 0};lock.lock();defer{lock.unlock()};return current?.reserved ?? 0}
  func setBlocked(_ value:Bool){lock.lock();blockedStatus=value;blockedStop=value;blockedClose=value;lock.unlock()}
  func nativeLoss(){lock.lock();current?.dropped+=1;current?.reserved+=1;lock.unlock()}
  func counts()->(Int,Int,Int,Int){lock.lock();defer{lock.unlock()};return(beginCalls,stopCalls,closeCalls,readCalls)}
  var backend:C.Backend{.init(identity:identity,begin:{[self] in begin($0)},stop:{[self] in stop($0)},status:{[self] in status($0)},read:{[self] in read($0)},close:{[self] in close($0)},snapshot:{[self] in snapshot($0)})}
 }
 final class Receiver:@unchecked Sendable {let lock=NSLock();var collector:C?,events=[Capture.LifecycleEvent]();private var hold=false
  func holdFinals(_ value:Bool){lock.lock();hold=value;lock.unlock()}
  func receive(_ e:Capture.LifecycleEvent){lock.lock();events.append(e);let c=collector,skip=hold && e.kind == .finalized;lock.unlock();if !skip{c?.receive(e)}}
  var rows:[Capture.LifecycleEvent]{lock.lock();defer{lock.unlock()};return events}}

 final class Rig {
  let capture:Capture,collector:C,native:Native,receiver:Receiver,owner=UUID(),sidecar:URL
  let identity=KleptonPewTrace.Identity(sourceSHA256:String(repeating:"a",count:64),settingsSHA256:String(repeating:"b",count:64),build:"synthetic_collector")
  var model=KleptonPewPew(),time=1.0
  init(_ root:URL,_ name:String,limits:C.Limits = .init(),hooks:C.IOHooks = .init(),native:Native = .init()) {
   let folder=root.appendingPathComponent(name),pew=folder.appendingPathComponent("pew");sidecar=folder.appendingPathComponent("native");self.native=native
   let receiver=Receiver();self.receiver=receiver
   capture=Capture(directory:pew,lifecycle:{receiver.receive($0)})
   collector=C(recorderLifetime:capture.recorderLifetime,directory:sidecar,recognizerDirectory:pew,backend:native.backend,limits:limits,ioHooks:hooks)
   receiver.collector=collector
  }
  func start()throws{try capture.arm(identity:identity);precondition(capture.beginIfReady(owner:owner,initialStates:[model.traceState(),KleptonPewPew().traceState()],gameReady:true))}
  @discardableResult func update(sample s:KleptonHandSample = .init(),rotations:KleptonPewTrace.JointRotations?=nil)->Capture.AcceptedOperation? {time+=0.01;let o=model.update(s,side:0,scale:1,observedAt:time,now:time,context:1);return capture.recordUpdate(owner:owner,hand:0,sample:s,side:0,scale:1,observedAt:time,now:time,context:1,output:o,after:model.traceState(),jointRotations:rotations)}
  func finish(){_=capture.finish(waitTimeout:2)}
  func outcome(_ count:Int=1)->C.Outcome{FireCollectorTests.wait("companion outcome"){self.collector.status.outcomes.count>=count};return collector.status.outcomes[count-1]}
  var binding:Capture.SessionIdentity{receiver.rows.first{$0.kind == .acceptedRecordingStarted}!.session}
 }
 static func rows(_ url:URL)throws->[[String:Any]]{try String(contentsOf:url,encoding:.utf8).split(separator:"\n").map{try JSONSerialization.jsonObject(with:Data($0.utf8)) as! [String:Any]}}
 static func rewriteRecognizerSchema(_ url:URL,header:Bool,updates:Bool)throws {
  var changed=[[String:Any]]()
  for var envelope in try rows(url) {
   let kind=envelope["kind"] as! String
   if (header && kind=="header") || (updates && kind=="operation") {
    var payload=try JSONSerialization.jsonObject(with:Data(base64Encoded:envelope["value"] as! String)!) as! [String:Any]
    if kind=="header" {payload["inputSchema"]="klepton_hand_sample_support_chain_v2"}
    else if payload["kind"] as? String=="update" {
     var update=payload["update"] as! [String:Any],sample=update["sample"] as! [String:Any]
     sample["inputSchema"]="klepton_hand_sample_support_chain_v2";sample.removeValue(forKey:"jointRotations")
     update["sample"]=sample;payload["update"]=update
    }
    let bytes=try JSONSerialization.data(withJSONObject:payload,options:[.sortedKeys])
    envelope["value"]=bytes.base64EncodedString();envelope["sha256"]=KleptonPewTrace.sha256(bytes)
   }
   changed.append(envelope)
  }
  var data=Data()
  for row in changed {data.append(try JSONSerialization.data(withJSONObject:row,options:[.sortedKeys]));data.append(10)}
  try data.write(to:url)
 }
 static func orientationBindingChecks(_ root:URL)throws {
  var quick=C.Limits();quick.drainGrace=0.3;quick.cleanupDuration=1
  var poses=[Float](repeating:0,count:182)
  for joint in 1..<26 {
   let offset=joint*7
   poses[offset]=Float(joint)*0.005;poses[offset+1]=Float(joint%5)*0.002;poses[offset+2]=0.1
   poses[offset+6]=joint%2==0 ? 1:-1
  }
  let frame=KleptonHandJoints(poses:poses,valid:KleptonHandJoints.mask,tracked:KleptonHandJoints.mask & ~(1<<9))
  let sample=KleptonHandSample(joints:frame),rotations=KleptonPewTrace.JointRotations(joints:frame,sample:sample)!
  let observed=Rig(root,"orientation-context",limits:quick)
  try observed.start();check(observed.update(sample:sample,rotations:rotations) != nil,"current valid/inferred rotation context is queued with the exact update")
  observed.finish();let outcome=observed.outcome()
  check(outcome.observationalComplete && !outcome.replayEligible,"v3 rotation recording binds without granting replay or physical provenance")
  let saved=try KleptonPewTrace.decodeJSONLines(Data(contentsOf:observed.capture.lastSavedURL!))
  let recorded=saved.compactMap {r->KleptonPewTrace.JointRotations? in
   if case .operation(let op)=r{return op.update?.sample.jointRotations};return nil
  }
  check(recorded==[rotations],"companion verification preserves signed quaternion bits and masks")
  for mode in ["legacy-complete","legacy-header-only","legacy-update-only"] {
   let gate=Gate(),rig=Rig(root,mode,limits:quick,hooks:.init(beforeRecognizerHash:{gate.pause()}))
   try rig.start();_=rig.update();rig.finish();gate.wait()
   try rewriteRecognizerSchema(rig.capture.lastSavedURL!,header:mode != "legacy-update-only",updates:mode != "legacy-header-only")
   gate.release.signal();let result=rig.outcome()
   if mode=="legacy-complete" {
    check(result.observationalComplete && result.recognizer != nil,"uniform legacy v2 remains readable with explicit matching fixture identity")
   } else {
    #if EXPECT_LEGACY_MIXED_ACCEPTANCE
    check(result.observationalComplete && result.recognizer != nil,"pre-fix collector reproduced mixed-schema false completion")
    #else
    check(!result.observationalComplete && result.recognizer==nil && result.faults.contains("recognizerIntegrity"),"mixed header/update schemas cannot become complete companion evidence")
    #endif
   }
  }
 }
 static func main()throws {
  let root=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(UUID().uuidString);try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  try orientationBindingChecks(root)
  #if !ORIENTATION_BINDING_ONLY
  var quick=C.Limits();quick.drainGrace=0.3;quick.cleanupDuration=1
  let normal=Rig(root,"normal",limits:quick)
  check(normal.native.counts().0==0 && normal.native.counts().3==0 && !FileManager.default.fileExists(atPath:normal.sidecar.path),"init is dormant and creates no files")
  try normal.start();let token=normal.update()!,lease=normal.collector.session.lease(for:token)!
  let ticket=normal.collector.beginProducer(session:normal.binding,epoch:lease.nativeEpoch,startRevision:lease.startRevision)!
  check(normal.native.emit(),"synthetic native event accepted");normal.collector.endProducer(ticket,issue:nil)
  wait("initial config/native records read"){normal.native.counts().3>0};normal.finish();let ok=normal.outcome()
  check(ok.observationalComplete && !ok.replayEligible && ok.nativeClosed && ok.nativeDrained,"complete observations remain explicitly non-replayable")
  let pew=try Data(contentsOf:normal.capture.lastSavedURL!),sha=SHA256.hash(data:pew).map{String(format:"%02x",$0)}.joined()
  check(ok.recognizer?.sha256==sha && ok.recognizer?.bytes==UInt64(pew.count),"footer binds actual finalized recognizer bytes")
  let file=try rows(ok.url!),footer=file.last!
  check(file.first!["native_payload_encoding"] as? String=="base64-json" && footer["runtime_identity_qualification"] as? String=="unqualified","explicit encoding and runtime identity boundary")
  check(file.filter{$0["kind"] as? String=="lifecycle"}.count>=3,"actual lifecycle observations persisted")
  for row in file where row["kind"] as? String=="native_event" {let bytes=Data(base64Encoded:row["payload"] as! String)!;check(SHA256.hash(data:bytes).map{String(format:"%02x",$0)}.joined()==row["payload_sha256"] as? String,"native payload digest exact");check((try JSONSerialization.jsonObject(with:bytes)) is [String:Any],"explicit JSON not struct padding")}
  let firstStart=normal.receiver.rows.first!,before=normal.native.counts().0
  normal.collector.receive(firstStart);usleep(40000)
  check(normal.native.counts().0==before && normal.collector.status.outcomes.count==1,"late started callback cannot recreate completed context/file")
  // Admitted mutation remains a separate in-flight fence after native stop.
  var delayedLimits=quick;delayedLimits.drainGrace=1
  let delayed=Rig(root,"delayed-producer",limits:delayedLimits);try delayed.start();let dtag=delayed.update()!,dl=delayed.collector.session.lease(for:dtag)!
  let dt=delayed.collector.beginProducer(session:delayed.binding,epoch:dl.nativeEpoch,startRevision:dl.startRevision)!
  delayed.finish();usleep(100000)
  check(delayed.collector.status.producerPending==1 && delayed.collector.status.outcomes.isEmpty && delayed.native.counts().2==0,"footer/close cannot overtake admitted producer")
  check(!delayed.native.emit(),"native stopped before delayed append")
  delayed.collector.endProducer(dt,issue:.nativeAppendNotReserved);let lost=delayed.outcome()
  check(!lost.observationalComplete && lost.producerIssues.contains("nativeAppendNotReserved") && lost.nativeClosed,"late append refusal preserved before incomplete footer")
  try delayed.start();let newTag=delayed.update()!,newLease=delayed.collector.session.lease(for:newTag)!
  delayed.collector.endProducer(dt,issue:.commitRefused)
  check(delayed.collector.session.lease(for:newTag)==newLease,"old producer cannot taint new epoch")
  delayed.finish();_=delayed.outcome(2)
  // IO stall cannot block native stop/close. Bounded pending ring reports loss.
  var small=quick;small.pendingEvents=1
  let gate=Gate(),blocked=Rig(root,"blocked-io",limits:small,hooks:.init(beforeOpen:{gate.pause()}));try blocked.start();_=blocked.update();gate.wait()
  for _ in 0..<8{_=blocked.native.emit()};blocked.finish()
  wait("native closes independently of IO"){blocked.native.counts().2>0}
  check(blocked.collector.status.pendingIO==1 && blocked.collector.status.outcomes.isEmpty,"file remains blocked while native is closed")
  gate.release.signal();let overflow=blocked.outcome()
  check(!overflow.observationalComplete && overflow.faults.contains("pendingLimit"),"IO queue loss is explicit")
  // A true footer cannot survive final sync failure as a completed filename.
  final class SyncCount:@unchecked Sendable{let lock=NSLock();var n=0;func sync(_ f:FileHandle)throws{lock.lock();n+=1;let fail=n==2;lock.unlock();if fail{throw CocoaError(.fileWriteUnknown)};try f.synchronize()}}
  let syncCount=SyncCount(),syncFail=Rig(root,"sync-failure",limits:quick,hooks:.init(synchronize:{try syncCount.sync($0)}));try syncFail.start();_=syncFail.update();wait("sync fixture config completed"){syncFail.native.counts().3>0};syncFail.finish();let partial=syncFail.outcome()
  check(!partial.observationalComplete && partial.url?.pathExtension=="partial" && partial.faults.contains("writeFailure"),"sync failure remains partial and incomplete")
  check(try rows(partial.url!).last!["observational_complete"] as? Bool==false,"written true footer is removed on finalization failure")
  // Collision occurs only after a true footer was synchronized and closed.
  // Repair must reopen our own inode, preserve the destination and clear true.
  let renameGate=Gate(),rename=Rig(root,"rename-collision",limits:quick,hooks:.init(beforeRecognizerHash:{renameGate.pause()}))
  try rename.start();_=rename.update();wait("rename fixture config completed"){rename.native.counts().3>0};rename.finish();renameGate.wait()
  let collision=rename.sidecar.appendingPathComponent(rename.binding.sessionID+".fire.jsonl"),sentinel=Data("existing destination".utf8)
  try sentinel.write(to:collision);renameGate.release.signal();let renamed=rename.outcome()
  check(!renamed.observationalComplete && renamed.url?.pathExtension=="partial","rename failure is not a completed file")
  check(try rows(renamed.url!).last!["observational_complete"] as? Bool==false,"rename-after-close clears formerly complete footer")
  check(try Data(contentsOf:collision)==sentinel,"existing destination never replaced")
  let writeFail=Rig(root,"partial-write",limits:quick,hooks:.init(write:{file,data in try file.write(contentsOf:data.prefix(max(1,data.count/2)));throw CocoaError(.fileWriteUnknown)}))
  try writeFail.start();_=writeFail.update();writeFail.finish();let torn=writeFail.outcome()
  check(!torn.observationalComplete && torn.faults.contains("writeFailure"),"partial file writes never become complete")
  if let url=torn.url {check(try rows(url).last!["observational_complete"] as? Bool==false,"partial write repair removes misleading terminal claim")}
  let configFail=Rig(root,"runtime-identity",limits:quick);try configFail.start();_=configFail.update();configFail.native.failedConfig();configFail.finish();let unqualified=configFail.outcome()
  check(!unqualified.observationalComplete && unqualified.faults.contains("identityInvalid"),"explicit runtime identity failure differs from merely unqualified metadata")
  var durationLimits=quick;durationLimits.duration=0.05
  let duration=Rig(root,"duration-limit",limits:durationLimits);try duration.start();_=duration.update()
  wait("diagnostic duration stop"){duration.native.counts().2>0}
  check(duration.capture.recording,"companion duration does not stop recognizer or controls")
  duration.finish();let limited=duration.outcome();check(!limited.observationalComplete && limited.faults.contains("durationLimit"),"independent duration bound is explicit incomplete evidence")
  // Digest verification checks actual content after the recognizer finalized.
  let hashGate=Gate(),tampered=Rig(root,"tampered-pew",limits:quick,hooks:.init(beforeRecognizerHash:{hashGate.pause()}));try tampered.start();_=tampered.update();tampered.finish();hashGate.wait()
  try Data("wrong file contents\n".utf8).write(to:tampered.capture.lastSavedURL!);hashGate.release.signal();let bad=tampered.outcome()
  check(!bad.observationalComplete && bad.recognizer==nil && bad.faults.contains("recognizerIntegrity"),"filename alone never proves recognizer identity")
  // Timeout finalizes incomplete; independent low-rate cleanup reconciles a
  // backend that later recovers, without rewriting/promoting that artifact.
  var fast=quick;fast.drainGrace=0.05;fast.cleanupDuration=1
  let recovering=Rig(root,"cleanup-recovery",limits:fast);try recovering.start();_=recovering.update();recovering.native.setBlocked(true);recovering.finish();let early=recovering.outcome()
  check(!early.observationalComplete && recovering.collector.status.pendingNative==1,"timeout retains unresolved exact epoch")
  let frozen=try Data(contentsOf:early.url!);recovering.native.setBlocked(false)
  wait("low-rate native cleanup"){recovering.collector.status.pendingNative==0}
  check(try Data(contentsOf:early.url!)==frozen,"cleanup never promotes or rewrites incomplete footer")
  let exhausted=Rig(root,"cleanup-exhausted",limits:fast);try exhausted.start();_=exhausted.update();exhausted.native.setBlocked(true);exhausted.finish();_=exhausted.outcome()
  wait("cleanup bound expires",timeout:3){exhausted.collector.status.cleanupExhausted==1}
  let pending=exhausted.collector.status.cleanup[0];exhausted.native.setBlocked(false)
  check(exhausted.collector.retryCleanup(session:pending.session,epoch:pending.epoch),"exact exhausted context can request bounded admin retry")
  wait("admin cleanup succeeds"){exhausted.collector.status.pendingNative==0}
  // Duration and producer timeout cannot create a complete early footer.
  var timeoutLimits=quick;timeoutLimits.drainGrace=0.05
  let late=Rig(root,"producer-timeout",limits:timeoutLimits);try late.start();let ltag=late.update()!,ll=late.collector.session.lease(for:ltag)!
  let lt=late.collector.beginProducer(session:late.binding,epoch:ll.nativeEpoch,startRevision:ll.startRevision)!
  late.finish();let timed=late.outcome();check(!timed.observationalComplete && timed.producerPending==1 && timed.faults.contains("drainTimeout"),"bounded producer timeout declares pending work")
  late.collector.endProducer(lt,issue:.nativeAppendNotReserved);wait("late ticket retired"){late.collector.status.producerPending==0}
  // Explicit native drops, invalid events/config identity and static identity.
  for reason in ["drop","invalid","snapshot","identity"] {
   let native=Native();if reason=="snapshot"{native.badSnapshot=true};if reason=="identity"{native.identity.nativeSourceSHA256="bad"}
   let rig=Rig(root,reason,limits:quick,native:native);try rig.start();_=rig.update()
   if reason=="drop"{native.nativeLoss()};if reason=="invalid"{_=native.emit(payload:Data([255]))}
   if reason=="snapshot"{wait("snapshot refusal exercised"){native.counts().3>0}}
   rig.finish();let o=rig.outcome();check(!o.observationalComplete,"refusal/drop/identity/encoding cannot be complete")
   if reason=="identity"{check(native.counts().0==0 && o.faults.contains("identityInvalid"),"malformed static identity refuses native arm")}
  }
  // File and directory limits preserve old files, stop only diagnostics.
  var quota=quick;quota.fileBytes=32768;quota.directoryBytes=32768;quota.files=1
  let big=Rig(root,"file-limit",limits:quota);try big.start();_=big.update();_=big.native.emit(payload:try JSONSerialization.data(withJSONObject:["data":String(repeating:"x",count:24000)]));big.finish();let full=big.outcome();check(!full.observationalComplete && full.faults.contains("fileLimit"),"actual encoded byte limit enforced")
  try big.start();_=big.update();big.finish();let storage=big.outcome(2);check(!storage.observationalComplete && storage.faults.contains("storageLimit"),"directory quota does not delete earlier recording")
  check(FileManager.default.fileExists(atPath:full.url!.path),"earlier sidecar preserved")
  // Two unfinished sidecars must not each reserve the same directory space.
  // Hold only lifecycle delivery; recognizer IO remains independent and rearmable.
  var shared=quick;shared.fileBytes=32768;shared.directoryBytes=32768;shared.files=8;shared.drainGrace=1
  let multi=Rig(root,"multi-quota",limits:shared);multi.receiver.holdFinals(true)
  try multi.start();_=multi.update();multi.finish();wait("first native close"){multi.native.counts().2==1}
  try multi.start();_=multi.update();multi.finish();wait("second native close"){multi.native.counts().2==2}
  multi.receiver.holdFinals(false)
  for event in multi.receiver.rows where event.kind == .finalized{multi.collector.receive(event)}
  wait("multi-context outcomes"){multi.collector.status.outcomes.count==2}
  check(multi.collector.status.outcomes.contains{$0.faults.contains("storageLimit")},"open sidecar growth budget prevents aggregate overcommit")
  let names=try FileManager.default.contentsOfDirectory(at:multi.sidecar,includingPropertiesForKeys:[.fileSizeKey])
  let total=try names.reduce(0){try $0+($1.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)}
  check(total<=shared.directoryBytes,"directory bytes stay within shared quota")
  #endif
  print("\(checks) companion collector checks passed. Synthetic native backend; no device/game or replay-eligibility claim.")
 }
}
