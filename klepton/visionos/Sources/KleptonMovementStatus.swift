import Foundation
import QuartzCore
import SwiftUI

// One bounded frame of status, not a trace or a recording of room/hand poses.
final class KleptonMovementStatus: @unchecked Sendable {
    static let shared=KleptonMovementStatus()
    private let lock=NSLock()
    private var session:UInt64?
    private var frame=KleptonMovementFrame()
    private var readySince:Double?
    private var hasFrame=false
    private var continueRequested=false
    func begin(_ token:UInt64) {
        lock.lock();defer{lock.unlock()}
        session=token;frame = .init();hasFrame=false;readySince=nil;continueRequested=false
    }
    func end(_ token:UInt64) {
        lock.lock();defer{lock.unlock()}
        guard token==session else{return}
        session=nil;frame = .init(cue:.paused);hasFrame=false;readySince=nil;continueRequested=false
    }
    func publish(_ next:KleptonMovementFrame,session token:UInt64) {
        lock.lock();defer{lock.unlock()}
        guard session==token,next.time.isFinite,!hasFrame || next.time>=frame.time else{return}
        if !next.readyForGame || (hasFrame && next.time-frame.time>0.2) {readySince=nil}
        else if readySince==nil {readySince=next.time}
        frame=next;hasFrame=true
    }
    func startFailed(_ token:UInt64) {
        lock.lock();defer{lock.unlock()}
        guard token==session else{return}
        frame = .init(cue:.startFailed);hasFrame=false;readySince=nil
    }
    func snapshot(at now:Double)->KleptonMovementFrame {
        lock.lock();defer{lock.unlock()}
        guard hasFrame else{return frame}
        guard now.isFinite,now>=frame.time-0.02,now-frame.time<=0.2 else {return .init(cue:.paused)}
        return frame
    }
    func startupReady(at now:Double)->Bool {
        lock.lock();defer{lock.unlock()}
        guard hasFrame,now.isFinite,
              now>=frame.time,now-frame.time<=0.2 else{return false}
        if continueRequested && frame.spaceReady {return true}
        guard frame.readyForGame,let readySince else{return false}
        return now-readySince>=0.6
    }
    func requestContinue(){lock.lock();continueRequested=true;lock.unlock()}
}

#if os(visionOS)
struct KleptonMovementReadinessView:View {
    @State private var frame=KleptonMovementFrame()
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Getting your movement ready").font(.title2.weight(.semibold))
            HStack(spacing:24) {
                Label(frame.roomReady ? "Room mapped":frame.roomRequired ? "Learning your surroundings":"Room awareness off",
                      systemImage:frame.roomReady ? "checkmark.circle.fill":"square.dashed")
                Label("Hands ready: \(frame.handsReady)/2",systemImage:"hand.raised")
            }.foregroundStyle(.secondary)
            Text(frame.readyForGame ? "Tracking is ready. Opening the game…":frame.cue.title).font(.headline)
            if !frame.readyForGame {Text(frame.cue.detail).foregroundStyle(.secondary)}
            if frame.spaceReady {
                Button("Continue to game") {
                    NSLog("[hands] movement choice=continue_game")
                    KleptonMovementStatus.shared.requestContinue()
                }
                Text("You can bring your hands into view during play. Open your fingers to rearm gestures when tracking recovers.").font(.callout).foregroundStyle(.secondary)
            } else if frame.roomRequired {
                Button("Continue with system protections only") {
                    NSLog("[hands] movement choice=system_protections_only")
                    KleptonHandTravel.setRoomMode(false)
                    KleptonRoomTracking.shared.disableRoomForCurrentGame()
                    KleptonChroma.shared.immersionFull = !Immersive.mixed
                    KleptonMovementStatus.shared.requestContinue()
                }
                Text("Turns off room awareness and point-to-teleport for this session. visionOS immersion protections remain.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(24).frame(maxWidth:660,alignment:.leading).glassBackgroundEffect()
        .task {
            while !Task.isCancelled {
                frame=KleptonMovementStatus.shared.snapshot(at:CACurrentMediaTime())
                try? await Task.sleep(for:.milliseconds(100))
            }
        }
    }
}

#endif
