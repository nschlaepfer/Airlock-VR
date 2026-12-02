import Foundation

protocol KleptonWorldRecenterTarget:AnyObject {
    func worldRecenter(began:Bool)
}

// Retained by the scene across SwiftUI recomputation. It addresses the live
// compositor instance, never a global current room token. The instance's room
// session fence rejects a callback that races with replacement or teardown.
final class KleptonWorldRecenterRelay: @unchecked Sendable {
    private let lock=NSLock()
    private weak var target:(any KleptonWorldRecenterTarget)?
    func bind(_ target:any KleptonWorldRecenterTarget) {
        lock.lock();self.target=target;lock.unlock()
    }
    func send(began:Bool) {
        lock.lock();let current=target;lock.unlock()
        current?.worldRecenter(began:began)
    }
}

// One preview run owns one gate. Scanner callbacks read it off the main actor;
// the UI checks it again on delivery, since recenter/close may happen in between.
// A stopped run never reactivates; a new preview allocates a new gate.
final class KleptonRoomPreviewEpoch: @unchecked Sendable {
    private let lock=NSLock()
    private var generation:UInt64=0
    private var active=true,recentering=false
    var current:UInt64 {lock.lock();defer{lock.unlock()};return generation}
    func accepts(_ expected:UInt64)->Bool {
        lock.lock();defer{lock.unlock()}
        return active && !recentering && generation==expected
    }
    func recenter(began:Bool) {
        lock.lock();defer{lock.unlock()}
        guard active,!(began && recentering) else{return}
        recentering=began;generation &+= 1
    }
    func stop() {
        lock.lock();defer{lock.unlock()}
        guard active else{return}
        active=false;recentering=false;generation &+= 1
    }
}
