import Foundation
@main enum FireSessionLifecycleTests {
 typealias Capture=KleptonPewTraceCapture
 typealias Event=Capture.LifecycleEvent
 static var checks=0
 static func check(_ ok:Bool,_ why:String){checks+=1;if !ok{fatalError(why)}}
 static let identity=KleptonPewTrace.Identity(sourceSHA256:String(repeating:"a",count:64),settingsSHA256:String(repeating:"b",count:64),build:"lifecycle-synthetic")
 static let states=[KleptonPewPew().traceState(),KleptonPewPew().traceState()]
 final class Gate:@unchecked Sendable {
  let entered=DispatchSemaphore(value:0),release=DispatchSemaphore(value:0)
  func pause(){entered.signal();release.wait()}
  func wait(){precondition(entered.wait(timeout:.now()+3) == .success)}
 }
 final class Native:@unchecked Sendable {
  let lock=NSLock();var next:UInt64=0,active:UInt64?,begins=[UInt64](),stops=[UInt64]()
  var refuseBegin=false,refuseStop=false,forcedEpoch:UInt64?
  func begin(_ s:Capture.SessionIdentity)->UInt64?{lock.lock();defer{lock.unlock()};if refuseBegin || active != nil{return nil};next+=1;let value=forcedEpoch ?? next;active=value;begins.append(value);return value}
  func stop(_ e:UInt64)->Bool{lock.lock();defer{lock.unlock()};stops.append(e);if refuseStop{return false};if active==e{active=nil};return true}
  var operations:KleptonFireTraceSession.NativeOperations{.init(begin:{[self] in begin($0)},stop:{[self] in stop($0)})}
  var counts:(Int,Int){lock.lock();defer{lock.unlock()};return(begins.count,stops.count)}
  func stopFailure(_ value:Bool){lock.lock();refuseStop=value;lock.unlock()}
 }
 final class Events:@unchecked Sendable {
  let lock=NSLock();var values=[Event](),adapter:KleptonFireTraceSession?
  var transitions=[KleptonFireTraceSession.Transition]()
  var statusProbe:(()->Void)?,delayFirstStart:Gate?,delayed=false
  let stopped=DispatchSemaphore(value:0),finalized=DispatchSemaphore(value:0)
  func receive(_ e:Event){
   lock.lock();values.append(e);let a=adapter,probe=statusProbe
   let gate=e.kind == .acceptedRecordingStarted && !delayed ? delayFirstStart:nil
   if gate != nil {delayed=true};lock.unlock()
   probe?();gate?.pause();if let transition=a?.receive(e){lock.lock();transitions.append(transition);lock.unlock()}
   if e.kind == .acceptanceStopped{stopped.signal()};if e.kind == .finalized{finalized.signal()}
  }
  var rows:[Event]{lock.lock();defer{lock.unlock()};return values}
  var outcomes:[KleptonFireTraceSession.Transition]{lock.lock();defer{lock.unlock()};return transitions}
  func waitFinal(){precondition(finalized.wait(timeout:.now()+3) == .success)}
  func waitStop(){precondition(stopped.wait(timeout:.now()+3) == .success)}
 }
 static func pair(_ root:URL,_ name:String,limits:Capture.Limits = .init(),hooks:Capture.IOHooks = .init(),events:Events = .init(),native:Native = .init())->(Capture,Events,Native,KleptonFireTraceSession){
  let c=Capture(directory:root.appendingPathComponent(name),limits:limits,clock:{1000},ioHooks:hooks,lifecycle:{events.receive($0)})
  let a=KleptonFireTraceSession(recorderLifetime:c.recorderLifetime,native:native.operations)
  events.adapter=a;events.statusProbe={[weak c] in _=c?.status;_=c?.recording;_=c?.canArm}
  return(c,events,native,a)
 }
 static func start(_ c:Capture,_ owner:UUID)throws{try c.arm(identity:identity);check(c.beginIfReady(owner:owner,initialStates:states,gameReady:true),"actual accepted start")}
 static func update(_ c:Capture,_ owner:UUID,_ time:Double=1)->Capture.AcceptedOperation? {
  var m=KleptonPewPew();let s=KleptonHandSample(),o=m.update(s,side:0,scale:1,observedAt:time,now:time,context:1)
  return c.recordUpdate(owner:owner,hand:0,sample:s,side:0,scale:1,observedAt:time,now:time,context:1,output:o,after:m.traceState())
 }
 static func main()throws{
  let root=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  let owner=UUID(),wrong=UUID()
  // Synchronous acceptance stop cannot wait for the blocked IO worker. Every
  // lifecycle callback reenters status above, proving recorder lock is free.
  let ioGate=Gate();let (c,events,native,adapter)=pair(root,"blocked",hooks:.init(beforeOpen:ioGate.pause))
  try c.arm(identity:identity);check(events.rows.isEmpty && native.counts.0==0,"arming never starts native capture")
  check(!c.beginIfReady(owner:owner,initialStates:states,gameReady:false),"not ready yet")
  check(events.rows.isEmpty,"claim without readiness emits no start")
  check(c.beginIfReady(owner:owner,initialStates:states,gameReady:true),"readiness accepted")
  ioGate.wait();check(c.beginIfReady(owner:owner,initialStates:states,gameReady:true),"repeat readiness stays true")
  check(native.counts.0==1 && events.rows.filter{$0.kind == .acceptedRecordingStarted}.count==1,"exactly one accepted-start callback")
  let tag=update(c,owner)!;let lease=adapter.lease(for:tag)!;check(lease.nativeEpoch==1 && lease.operation==tag,"lease uses exact accepted operation")
  let count=events.rows.count;check(c.finish(owner:wrong),"foreign teardown does not wait")
  check(events.rows.count==count && adapter.lease(for:tag) != nil,"foreign teardown cannot stop native lease")
  check(!c.finish(owner:owner,waitTimeout:0),"blocked file IO not drained")
  check(native.counts.1==1 && adapter.lease(for:tag)==nil,"native acceptance stops promptly despite blocked IO")
  let stoppedTransition=events.outcomes.last!
  check(stoppedTransition.event.session.sessionID==tag.sessionID && stoppedTransition.previousNative?.nativeEpoch==lease.nativeEpoch && stoppedTransition.previousNative?.nativeAcceptanceStopped==true && stoppedTransition.snapshot.activeEpoch==nil,"returned transition copies exact disabled native epoch outside locks")
  let stop=events.rows.last!;check(stop.kind == .acceptanceStopped && stop.lastAcceptedSequence==1 && stop.lastSequence==1 && !stop.incomplete,"exact stop prefix")
  ioGate.release.signal();events.waitFinal();check(c.canArm,"final IO retirement permits rearm")
  let final=events.rows.last!;check(final.kind == .finalized && final.finalization?.complete==true && final.finalization?.writtenOperations==1,"finalized means actual file result")
  check(KleptonPewTrace.replayFile(c.lastSavedURL!,expectedIdentity:identity).parity,"recorder file behavior preserved")
  // A real IO failure overtakes a delayed Started callback; another session
  // starts before old delivery resumes. No native epoch opens for the old one.
  let startGate=Gate(),delayedEvents=Events();delayedEvents.delayFirstStart=startGate
  let failureLock=NSLock();var firstWrite=true
  let hooks=Capture.IOHooks(write:{file,data in failureLock.lock();let fail=firstWrite;firstWrite=false;failureLock.unlock();if fail{throw CocoaError(.fileWriteUnknown)};try file.write(contentsOf:data)})
  let (late,lateEvents,lateNative,lateAdapter)=pair(root,"late-start",hooks:hooks,events:delayedEvents)
  try late.arm(identity:identity);let beginDone=DispatchSemaphore(value:0)
  DispatchQueue.global().async {_=late.beginIfReady(owner:owner,initialStates:states,gameReady:true);beginDone.signal()}
  startGate.wait();lateEvents.waitStop();lateEvents.waitFinal()
  check(lateNative.counts.0==0 && late.canArm,"failure fenced native before delayed start arrived")
  try start(late,owner);let newer=update(late,owner)!,newLease=lateAdapter.lease(for:newer)!
  startGate.release.signal();check(beginDone.wait(timeout:.now()+3) == .success,"delayed old begin completes")
  check(lateNative.counts.0==1 && lateAdapter.lease(for:newer)==newLease,"late old start cannot reopen or displace newer epoch")
  let oldFinal=lateEvents.rows.first{$0.kind == .finalized}!
  lateAdapter.receive(oldFinal);check(lateAdapter.lease(for:newer)==newLease,"late old finalized never stops newer lease")
  _=late.finish(owner:owner,waitTimeout:2);lateEvents.waitFinal()
  // Queue refusal has a reserved missing operation slot, distinct from the
  // accepted prefix. Stop fires before the stalled writer sees that suffix.
  var limits=Capture.Limits();limits.pendingOperations=1
  let pressureGate=Gate();let (pressure,pEvents,pNative,pAdapter)=pair(root,"pressure",limits:limits,hooks:.init(beforeOpen:pressureGate.pause))
  try start(pressure,owner);pressureGate.wait();let accepted=update(pressure,owner)!
  check(update(pressure,owner,2)==nil,"full queue returns no accepted token")
  let rejected=pEvents.rows.last!;check(rejected.reason == .backpressure && rejected.lastAcceptedSequence==1 && rejected.lastSequence==2 && rejected.incomplete,"backpressure prefix/gap preserved")
  check(pNative.counts.1==1 && pAdapter.lease(for:accepted)==nil,"backpressure ends native promptly")
  pressureGate.release.signal();pEvents.waitFinal();check(pEvents.rows.last!.finalization?.droppedOperations==1 && pEvents.rows.last!.finalization?.complete==false,"lost suffix explicit in finalized evidence")
  // IO failure after an ordinary stop escalates at a newer revision.
  let escalationGate=Gate();let (esc,escEvents,escNative,escAdapter)=pair(root,"escalation",hooks:.init(beforeOpen:escalationGate.pause,write:{_,_ in throw CocoaError(.fileWriteUnknown)}))
  try start(esc,owner);escalationGate.wait();_=update(esc,owner);_=esc.finish(waitTimeout:0)
  escalationGate.release.signal();escEvents.waitFinal();let stopped=escEvents.rows.filter{$0.kind == .acceptanceStopped}
  check(stopped.count==2 && stopped[0].reason == .userStopped && stopped[1].reason == .writeFailure && stopped[1].revision>stopped[0].revision,"IO failure escalation is separate and ordered")
  check(escNative.counts.1==1 && escAdapter.status.records.last!.incomplete,"escalation preserves companion incompleteness without reopening native")
  // A failure only at final sync is a finalization failure, not success.
  let syncLock=NSLock();var syncs=0
  let (sync,syncEvents,_,syncAdapter)=pair(root,"final-sync",hooks:.init(synchronize:{file in syncLock.lock();syncs+=1;let fail=syncs==2;syncLock.unlock();if fail{throw CocoaError(.fileWriteUnknown)};try file.synchronize()}))
  try start(sync,owner);_=update(sync,owner);_=sync.finish(waitTimeout:2);syncEvents.waitFinal()
  let failedFinal=syncEvents.rows.last!;check(failedFinal.reason == .writeFailure && failedFinal.finalization?.complete==false && failedFinal.incomplete,"final synchronization cannot report complete")
  check(syncAdapter.status.records.last!.incomplete,"final failure retained by adapter")
  // Foreign producer stops the exact existing owner, never creates a new one.
  let (foreign,fEvents,fNative,fAdapter)=pair(root,"foreign")
  try start(foreign,owner);let ftag=update(foreign,owner)!;check(update(foreign,wrong)==nil,"foreign update rejected")
  fEvents.waitFinal();check(fEvents.rows.first{$0.kind == .acceptanceStopped}?.session.owner==owner,"stop identity remains original owner")
  check(fAdapter.lease(for:ftag)==nil && fNative.counts.0==1,"foreign producer cannot replace lease")
  let neverStarted=KleptonFireTraceSession(recorderLifetime:foreign.recorderLifetime,native:Native().operations)
  check(neverStarted.lease(for:ftag)==nil,"operation token cannot start a native epoch")
  let another=KleptonFireTraceSession(recorderLifetime:UUID(),native:Native().operations)
  another.receive(fEvents.rows[0]);check(another.status.highWaterRevision==0,"foreign recorder lifetime ignored")
  // Stop refusal disables token conversion and blocks a newer native begin.
  let (refused,rEvents,rNative,rAdapter)=pair(root,"stop-refused")
  try start(refused,owner);let oldTag=update(refused,owner)!;rNative.stopFailure(true)
  _=refused.finish(waitTimeout:2);rEvents.waitFinal();check(rAdapter.status.nativeStopPending && rAdapter.lease(for:oldTag)==nil,"failed native stop never leaves an admissible lease")
  try start(refused,owner);let refusedTag=update(refused,owner)!;check(rNative.counts.0==1 && rAdapter.lease(for:refusedTag)==nil,"pending old stop blocks new epoch")
  rNative.stopFailure(false);_=refused.finish(waitTimeout:2);rEvents.waitFinal();check(!rAdapter.status.nativeStopPending && rAdapter.status.records.last!.incomplete,"refused begin remains explicit incomplete evidence")
  // Stop-busy recovery is exact even while file IO cannot make progress.
  let retryGate=Gate();let (retryCapture,retryEvents,retryNative,retryAdapter)=pair(root,"retry-busy",hooks:.init(beforeOpen:retryGate.pause))
  try start(retryCapture,owner);retryGate.wait();let retryTag=update(retryCapture,owner)!,retryLease=retryAdapter.lease(for:retryTag)!
  let retrySession=retryEvents.rows.first!.session;retryNative.stopFailure(true);_=retryCapture.finish(waitTimeout:0)
  let watermark=retryAdapter.status.highWaterRevision
  check(!retryAdapter.retryStop(session:retrySession,nativeEpoch:retryLease.nativeEpoch+1).matched,"wrong epoch retry cannot touch pending lease")
  check(!retryAdapter.retryStop(session:fEvents.rows[0].session,nativeEpoch:retryLease.nativeEpoch).matched,"foreign session retry cannot touch pending lease")
  let busy=retryAdapter.retryStop(session:retrySession,nativeEpoch:retryLease.nativeEpoch)
  check(busy.matched && !busy.acceptanceStopped && busy.snapshot.nativeStopPending,"busy retry remains non-admitting")
  retryNative.stopFailure(false);let retried=retryAdapter.retryStop(session:retrySession,nativeEpoch:retryLease.nativeEpoch)
  check(retried.matched && retried.acceptanceStopped && retried.record?.nativeAcceptanceStopped==true,"exact retry stops before stalled IO drains")
  check(retryAdapter.status.highWaterRevision==watermark && retryAdapter.lease(for:retryTag)==nil,"retry does not advance lifecycle or revive token")
  let stoppedCount=retryNative.counts.1
  check(retryAdapter.retryStop(session:retrySession,nativeEpoch:retryLease.nativeEpoch).acceptanceStopped && retryNative.counts.1==stoppedCount,"retained exact stop acknowledgement does not call native twice")
  retryGate.release.signal();retryEvents.waitFinal()
  try start(retryCapture,owner);let afterRetry=update(retryCapture,owner)!,afterLease=retryAdapter.lease(for:afterRetry)!
  _=retryAdapter.retryStop(session:retrySession,nativeEpoch:retryLease.nativeEpoch)
  check(retryAdapter.lease(for:afterRetry)==afterLease,"old exact retry cannot stop replacement epoch")
  retryGate.release.signal();_=retryCapture.finish(waitTimeout:2);retryEvents.waitFinal()
  let beginRefused=Native();beginRefused.refuseBegin=true
  let (noBegin,bEvents,_,bAdapter)=pair(root,"begin-refused",native:beginRefused)
  try start(noBegin,owner);let btag=update(noBegin,owner)!
  check(bAdapter.lease(for:btag)==nil && bAdapter.status.records.last!.issues.contains(.beginRefused),"native begin failure is explicit and cannot be repaired by token")
  _=noBegin.finish(waitTimeout:2);bEvents.waitFinal()
  check(bEvents.rows.last!.finalization?.complete==true && bAdapter.status.records.last!.incomplete,"complete recognizer trace does not erase failed native admission")
  for stopFails in [false,true] {
   let invalidNative=Native();invalidNative.forcedEpoch=UInt64.max;invalidNative.refuseStop=stopFails
   let (badEpoch,badEvents,_,badAdapter)=pair(root,stopFails ? "max-pending":"max-clean",native:invalidNative)
   try start(badEpoch,owner);let invalidTag=update(badEpoch,owner)!
   let badSession=badEvents.rows.first!.session
   check(badAdapter.lease(for:invalidTag)==nil && badAdapter.status.records.last!.issues.contains(.invalidNativeEpoch),"reserved epochMAX never grants lease")
   check(invalidNative.counts.1==1 && badAdapter.status.nativeStopPending==stopFails,"invalid returned epoch gets exact bounded stop attempt")
   if stopFails {invalidNative.stopFailure(false);let cleaned=badAdapter.retryStop(session:badSession,nativeEpoch:UInt64.max);check(cleaned.acceptanceStopped && cleaned.record?.nativeEpoch==UInt64.max,"refused invalid epoch cleanup remains exact")}
   _=badEpoch.finish(waitTimeout:2);badEvents.waitFinal()
   check(badEvents.rows.last!.finalization?.complete==true && badAdapter.status.records.last!.incomplete,"invalid native epoch cannot taint recognizer acceptance or imply paired success")
  }
  // Recorder revision exhaustion fences diagnostics, while ordinary recording
  // and accepted-token output remain intact and replayer-valid.
  let (overflow,oEvents,oNative,oAdapter)=pair(root,"overflow")
  overflow.testSeedLifecycleRevision(UInt64.max-1);try start(overflow,owner);let otag=update(overflow,owner)!
  check(oAdapter.lease(for:otag) != nil,"last unique revision remains usable")
  _=overflow.finish(waitTimeout:2);oEvents.waitFinal()
  check(oAdapter.status.revisionExhausted && oAdapter.lease(for:otag)==nil && oNative.counts.1==1,"overflow permanently disables companion")
  check(KleptonPewTrace.replayFile(overflow.lastSavedURL!,expectedIdentity:identity).parity,"revision overflow does not change recorder file acceptance")
  try start(overflow,owner);check(update(overflow,owner) != nil,"recognizer recording remains available")
  _=overflow.finish(waitTimeout:2);oEvents.waitFinal();check(oNative.counts.0==1,"later event cannot escape exhausted lifecycle")
  // Bounded retained outcomes; a stale finalization cannot evict active lease.
  var manyLimits=Capture.Limits();manyLimits.files=32
  let (many,mEvents,_,mAdapter)=pair(root,"many",limits:manyLimits)
  var firstFinal:Event?
  for _ in 0..<12 {try start(many,owner);_=update(many,owner);_=many.finish(waitTimeout:2);mEvents.waitFinal();if firstFinal==nil{firstFinal=mEvents.rows.last};check(mAdapter.status.records.count<=8,"retained state bounded")}
  try start(many,owner);let mtag=update(many,owner)!,current=mAdapter.lease(for:mtag)!
  mAdapter.receive(firstFinal!);check(mAdapter.status.historyEvicted && mAdapter.status.records.count==8 && mAdapter.lease(for:mtag)==current,"late evicted final is harmless to active lease")
  _=many.finish(waitTimeout:2);mEvents.waitFinal()
  // A returned transition preserves the old stopped epoch even if adding
  // its replacement evicts that old record from bounded history.
  let oldStart=mEvents.rows.last{$0.kind == .acceptedRecordingStarted}!
  let probeNative=Native(),probe=KleptonFireTraceSession(recorderLifetime:many.recorderLifetime,native:probeNative.operations)
  probe.receive(oldStart)
  for event in mEvents.rows.filter({$0.kind == .finalized && $0.revision<oldStart.revision}) {probe.receive(event)}
  try start(many,owner);let replacementStart=mEvents.rows.last{$0.kind == .acceptedRecordingStarted}!
  let replacement=probe.receive(replacementStart)
  check(replacement.previousNative?.session==oldStart.session && replacement.previousNative?.nativeAcceptanceStopped==true,"replacement returns exact previous stopped lease despite eviction")
  check(replacement.eventRecord?.session==replacementStart.session && replacement.eventRecord?.nativeEpoch==2,"replacement event record cannot alias previous lease")
  _=update(many,owner);_=many.finish(waitTimeout:2);mEvents.waitFinal()
  check(replacement.snapshot.activeEpoch==2,"returned snapshots are immutable after later recorder notifications")
  // Cancelled unstarted arms retire identity but never open native recording.
  let (armed,aEvents,aNative,_)=pair(root,"armed-cancel")
  try armed.arm(identity:identity);_=armed.finish();aEvents.waitFinal()
  check(aNative.counts.0==0 && aEvents.rows.count==2 && !aEvents.rows[0].started,"unstarted cancellation emits terminal evidence only")
  print("\(checks) recorder/native-session lifecycle checks passed; pure injected native operations, no C/device/game.")
 }
}
