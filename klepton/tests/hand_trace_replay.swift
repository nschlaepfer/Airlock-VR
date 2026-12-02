// Wrist-relative basic-mapper baseline for HandCapture schema1/2 only.
// It reuses observation time as processing time and omits Pew, teleport,
// lifecycle arbitration and native transport. This is not faithful original
// decision replay. New Pew traces belong to pew_trace_replay.swift instead.
import Foundation
import CryptoKit
import simd
@main struct HandTraceReplay {
    static func main() {
        do {try run()}
        catch {
            FileHandle.standardError.write(Data("Unsupported or malformed wrist-relative mapper trace; Pew records require pew_trace_replay.\n".utf8))
            exit(2)
        }
    }
    static func run() throws {
        guard (2...3).contains(CommandLine.arguments.count) else { throw CocoaError(.fileReadInvalidFileName) }
        let modeName = CommandLine.arguments.count == 3 ? CommandLine.arguments[2] : KleptonHandTriggerMode.defaultMode.rawValue
        guard let mode = KleptonHandTriggerMode(rawValue: modeName) else { throw CocoaError(.coderInvalidValue) }
        let data=try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
        let text=String(decoding:data,as:UTF8.self)
        let lines=text.split(separator:"\n")
        guard let first=lines.first,
              let header=try JSONSerialization.jsonObject(with:Data(first.utf8)) as? [String:Any],
              header["kind"] as? String=="session",let schema=header["schema"] as? Int,(1...2).contains(schema),
              header["representation"] as? String=="wrist-relative-metres-xyzw" else {throw CocoaError(.coderReadCorrupt)}
        var ended=false,frames=0
        for line in lines.dropFirst() {
            guard let row=try JSONSerialization.jsonObject(with:Data(line.utf8)) as? [String:Any],!ended else {throw CocoaError(.coderReadCorrupt)}
            switch row["kind"] as? String {
            case "frame":frames+=1
            case "end":ended=true
            default:throw CocoaError(.coderReadCorrupt)
            }
        }
        guard frames>0 else {throw CocoaError(.coderReadCorrupt)}
        var mappers=[KleptonHandGestureStream(triggerMode: mode),KleptonHandGestureStream(triggerMode: mode)]
        func emit(_ value:[String:Any]) throws {
            let encoded=try JSONSerialization.data(withJSONObject:value,options:[.sortedKeys])
            print(String(decoding:encoded,as:UTF8.self))
        }
        try emit(["kind":"baseline","trace_sha256":SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined(),
                  "game_execution":false,"faithful_original_decision_parity":false,
                  "scope":"wrist_relative_basic_mapper_baseline","clock_policy":"observation_time_reused_as_processing_time",
                  "trigger_mode":mode.rawValue,"channels":["trigger","grip","primary","secondary","menu","inventory","stick"]])
        for line in lines.dropFirst() {
            let raw=Data(line.utf8)
            let object=try JSONSerialization.jsonObject(with:raw) as! [String:Any]
            guard object["kind"] as? String=="frame" else {continue}
            let f=try JSONDecoder().decode(KleptonHandTraceFrame.self,from:raw)
            guard (0...1).contains(f.hand),f.joints.count==182 else {throw CocoaError(.coderInvalidValue)}
            let joints=KleptonHandJoints(poses:f.joints,valid:f.validMask,tracked:f.tracked)
            let sample=KleptonHandSample(joints:joints)
            let o=mappers[f.hand].update(sample,hand:f.hand,observedAt:f.time,now:f.time,poseTracked:sample.tracked)
            let values:[Float]=[o.trigger,o.grip,o.primary ? 1:0,o.secondary ? 1:0,o.menu ? 1:0,o.stickClick ? 1:0,o.stickTouched ? 1:0]
            try emit(["kind":"prediction","time":f.time,"hand":f.hand,"values":values,
                      "trigger_diagnostic":o.triggerDiagnostic.rawValue])
        }
    }
}
