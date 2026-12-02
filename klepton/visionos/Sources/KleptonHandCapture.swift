import Foundation
import simd

// Portable trace format: no camera images, accounts, or absolute room position.
// Prompted actions are collection instructions, never automatic ground truth.
struct KleptonHandTraceFrame: Codable {
    var kind = "frame"
    var time: Double
    var hand: Int
    var tracked: UInt32
    var valid: UInt32? = nil
    var validMask: UInt32 { valid ?? tracked }
    var joints: [Float]

    static func make(time: Double, hand: Int, tracked: UInt32, valid: UInt32? = nil, poses: [Float]) throws -> Self {
        guard poses.count == 182, time.isFinite, time >= 0, (0...1).contains(hand) else {
            throw CocoaError(.coderInvalidValue)
        }
        let frame = KleptonHandJoints(poses: poses, valid: valid ?? tracked, tracked: tracked)
        var normalized = [Float](repeating: 0, count: 182)
        guard let wrist = frame.point(1) else { return .init(time:time,hand:hand,tracked:0,valid:0,joints:normalized) }
        let p = frame.poses
        let inverse = simd_quatf(vector: SIMD4(p[10],p[11],p[12],p[13])).inverse
        for i in 1..<26 where frame.valid & (1 << i) != 0 {
            let o = i*7, position = inverse.act(frame.point(i)!-wrist)
            let q = inverse * simd_quatf(vector: SIMD4(p[o+3],p[o+4],p[o+5],p[o+6]))
            normalized.replaceSubrange(o..<(o+7), with:[position.x,position.y,position.z,q.imag.x,q.imag.y,q.imag.z,q.real])
        }
        return .init(time:time,hand:hand,tracked:frame.tracked,valid:frame.valid,joints:normalized)
    }

}

// State is protected by lock; file handles and encoding live only on io.
// A bounded queue drops recording samples instead of blocking hand input.
final class KleptonHandCapture: @unchecked Sendable {
    static let shared = KleptonHandCapture(directory: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("hand-calibration", isDirectory: true), origin: .deviceARKit)
    enum Origin: String { case deviceARKit = "device_arkit", syntheticFixture = "synthetic_fixture" }
    private final class Session: @unchecked Sendable {
        let id = UUID().uuidString
        let action: String
        let armed = Date()
        var start: Double?
        var last = [-Double.infinity, -Double.infinity]
        var count = 0, pending = 0, dropped = 0
        // Accessed only on io:
        var file: FileHandle?
        var failed = false
        init(action: String) { self.action = action }
    }
    private let directory: URL
    private let duration: Double
    private let origin: Origin
    private let lock = NSLock()
    private let io = DispatchQueue(label: "local.hand-capture", qos: .utility)
    private var session: Session?
    private var message = "Recording is off."

    init(directory: URL, duration: Double = 30, origin: Origin = .syntheticFixture) {
        self.directory = directory; self.duration = duration; self.origin = origin
    }
    var status: String { lock.lock(); defer { lock.unlock() }; return message }
    var active: Bool { lock.lock(); defer { lock.unlock() }; return session != nil }

    func arm(action: String = "unlabelled") throws {
        guard ["unlabelled","relaxed","point","pinch","grip","release"].contains(action) else {
            throw CocoaError(.coderInvalidValue)
        }
        lock.lock(); defer { lock.unlock() }
        guard session == nil else { throw CocoaError(.fileWriteFileExists) }
        session = Session(action: action)
        message = "Ready to record after the next game image appears. Expires in five minutes."
    }

    func record(poses: [Float], tracked: UInt32, valid: UInt32? = nil, hand: Int, at time: Double, gameReady: Bool) {
        guard (0...1).contains(hand), time.isFinite else { return }
        lock.lock(); defer { lock.unlock() }
        guard let s = session else { return }
        if s.start == nil && Date().timeIntervalSince(s.armed) > 300 { finishLocked(s, reason: "expired"); return }
        guard gameReady else { return }
        if s.start == nil {
            s.start = time
            io.async { [self] in
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let url = directory.appendingPathComponent(s.id + ".jsonl")
                    guard !FileManager.default.fileExists(atPath: url.path), FileManager.default.createFile(atPath: url.path, contents: nil) else {
                        throw CocoaError(.fileWriteFileExists)
                    }
                    s.file = try FileHandle(forWritingTo: url)
                    let header: [String: Any] = ["kind":"session", "schema":2, "id":s.id,
                        "source":origin.rawValue,
                        "sampling":"unpredicted_anchor",
                        "joint_confidence":"separate_valid_and_tracked_masks",
                        "representation":"wrist-relative-metres-xyzw", "max_sample_rate_hz":120,
                        "requested_action":s.action, "annotations_reviewed":false,
                        "camera_images":false, "duration_limit_seconds":duration]
                    var data = try JSONSerialization.data(withJSONObject: header, options: [.sortedKeys]); data.append(10)
                    try s.file?.write(contentsOf: data)
                } catch { s.failed = true }
            }
        }
        let elapsed = time - s.start!
        guard elapsed >= 0 else { return }
        if elapsed >= duration { finishLocked(s, reason: "duration_complete"); return }
        // Preserve the current system's observation cadence instead of
        // downsampling a 90 Hz stream to 45 Hz with a 60 Hz interval gate.
        if time - s.last[hand] < 1.0/120 { return }
        if s.pending >= 8 { s.dropped += 1; return }
        s.last[hand] = time; s.pending += 1; s.count += 1
        message = "Recording hand motion: \(Int(elapsed)) of \(Int(duration)) seconds."
        io.async { [self] in
            do {
                let frame = try KleptonHandTraceFrame.make(time: elapsed, hand: hand, tracked: tracked, valid: valid, poses: poses)
                var data = try JSONEncoder().encode(frame); data.append(10)
                if !s.failed { try s.file?.write(contentsOf: data) }
            } catch { s.failed = true }
            lock.lock(); s.pending -= 1; lock.unlock()
        }
    }

    private func finishLocked(_ s: Session, reason: String) {
        session = nil
        let count = s.count, dropped = s.dropped
        message = s.start == nil ? "Recording cancelled." : "Finishing the local recording."
        io.async { [self] in
            if let file = s.file {
                do {
                    let footer: [String: Any] = ["kind":"end", "frames":count, "dropped":dropped,
                        "complete":!s.failed, "reason":reason]
                    var data = try JSONSerialization.data(withJSONObject: footer, options: [.sortedKeys]); data.append(10)
                    try file.write(contentsOf: data); try file.synchronize(); try file.close()
                } catch { s.failed = true }
            }
            lock.lock()
            if session == nil {
                message = s.start == nil ? "Recording cancelled."
                    : s.failed ? "Recording could not be saved." : "Recording saved on this headset."
            }
            lock.unlock()
        }
    }

    func finish(reason: String = "cancelled", wait: Bool = false) {
        lock.lock(); if let s = session { finishLocked(s, reason: reason) }; lock.unlock()
        if wait { io.sync {} }
    }
}
