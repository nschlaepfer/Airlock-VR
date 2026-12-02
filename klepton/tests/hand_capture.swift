import Foundation
import simd
@main struct CaptureTests {
    static func main() throws {
        let root=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(UUID().uuidString)
        var original=[Float](repeating:0,count:26*7)
        for i in 1..<26 {original[i*7]=Float(i)*0.003;original[i*7+1]=Float(i%4)*0.004;original[i*7+2]=Float(i)*0.002;original[i*7+6]=1}
        let rotation=simd_quatf(angle:0.7,axis:SIMD3<Float>(0,1,0)),translation=SIMD3<Float>(8,-3,2)
        var transformed=original
        for i in 1..<26 {
            let o=i*7,p=rotation.act(SIMD3(original[o],original[o+1],original[o+2]))+translation
            transformed.replaceSubrange(o..<(o+7),with:[p.x,p.y,p.z,rotation.imag.x,rotation.imag.y,rotation.imag.z,rotation.real])
        }
        let a=try KleptonHandTraceFrame.make(time:0,hand:0,tracked:0x03fffffe,poses:original)
        let b=try KleptonHandTraceFrame.make(time:0,hand:0,tracked:0x03fffffe,poses:transformed)
        for i in 0..<a.joints.count {precondition(abs(a.joints[i]-b.joints[i])<0.00001,"Trace retained room coordinates")}
        let lost=try KleptonHandTraceFrame.make(time:0,hand:0,tracked:0,poses:original)
        precondition(lost.tracked==0 && lost.joints.allSatisfy{$0==0})
        var outlier=original;outlier[8*7]=2
        let rejected=try KleptonHandTraceFrame.make(time:0,hand:0,tracked:0x03fffffe,poses:outlier)
        precondition(rejected.tracked & (1 << 8)==0 && rejected.joints[56..<63].allSatisfy{$0==0})
        let inferred=try KleptonHandTraceFrame.make(time:0,hand:0,tracked:2,valid:0x03fffffe,poses:original)
        precondition(inferred.validMask==0x03fffffe && inferred.tracked==2 && inferred.joints[56] != 0)
        let inconsistent=KleptonHandJoints(poses:original,valid:2,tracked:0x03fffffe)
        precondition(inconsistent.tracked==2 && inconsistent.point(8)==nil)
        let capture=KleptonHandCapture(directory:root,duration:0.2)
        try capture.arm(action:"pinch")
        capture.record(poses:original,tracked:0x03fffffe,hand:0,at:10,gameReady:false)
        capture.finish(wait:true)
        precondition(!FileManager.default.fileExists(atPath:root.path),"Recording started before game readiness")
        precondition(capture.status=="Recording cancelled.")
        try capture.arm(action:"pinch")
        for i in 0..<5 {for hand in 0...1 {
            capture.record(poses:original,tracked:i==2 ? 0:0x03fffffe,hand:hand,at:100+Double(i)*0.02,gameReady:true)
        }}
        capture.record(poses:original,tracked:0,hand:0,at:100.21,gameReady:true)
        capture.finish(wait:true)
        precondition(!capture.active)
        let files=try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)
        precondition(files.count==1)
        let lines=try String(contentsOf:files[0],encoding:.utf8).split(separator:"\n")
        let rows=try lines.map {try JSONSerialization.jsonObject(with:Data($0.utf8)) as! [String:Any]}
        precondition(rows.first?["kind"] as? String=="session" && rows.last?["kind"] as? String=="end")
        precondition(rows.first?["annotations_reviewed"] as? Bool==false)
        precondition(rows.first?["camera_images"] as? Bool==false)
        precondition(rows.first?["source"] as? String=="synthetic_fixture")
        precondition(rows.first?["schema"] as? Int==2)
        precondition(rows.first?["joint_confidence"] as? String=="separate_valid_and_tracked_masks")
        let frames=rows.filter{$0["kind"] as? String=="frame"}
        precondition(!frames.isEmpty && frames.count==rows.last?["frames"] as? Int)
        precondition(rows.last?["complete"] as? Bool==true)
        precondition(rows.last?["reason"] as? String=="duration_complete")
        for frame in frames {
            precondition((frame["time"] as! Double)<0.2)
            precondition((frame["joints"] as! [Double]).count==182)
        }
        print("Hand capture: coordinate invariance, tracking loss, explicit arming, readiness, cancellation, bounded duration and complete local trace passed.")
        print("Synthetic trace fixture: \(files[0].path)")
    }
}
