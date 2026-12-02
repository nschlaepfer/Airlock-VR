import Foundation

@main enum RoomScanCaptureTests {
    static var checks=0,failures=0
    static func check(_ value:Bool,_ why:String) {
        checks+=1;if !value {failures+=1;print("FAIL: \(why)")}
    }
    static func main() {
        for initial:UInt64 in [0,1,1000,UInt64.max-3] {
            // 0 stable; 1 after head; 2 after room; 3 during geometry;
            // 4 after capture while the detached build is running.
            for interrupt in 0...4 {
                var epoch=initial,reads=0
                let context={epoch}
                let capture=KleptonRoomScanCapture(context:context)
                let head=epoch
                if interrupt==1 {epoch+=2}
                let room=epoch
                if interrupt==2 {epoch+=2}
                let mesh=capture.readGeometry(context:context) { ()->UInt64 in
                    reads+=1;let value=epoch
                    if interrupt==3 {epoch+=2}
                    return value
                }
                if interrupt==4 {epoch+=2}
                // This is the existing final generation check at the map owner.
                let published=mesh != nil && capture.generation==epoch
                check(published == (interrupt==0),"interrupted capture cannot publish under a new context")
                check(!published || (head==epoch && room==epoch && mesh==epoch),
                      "published inputs all belong to the tagged context")
                if interrupt==1 || interrupt==2 {
                    check(reads==0,"known interruption avoids geometry read and detached work")
                }
                // A fresh attempt after the change must recover normally.
                let retry=KleptonRoomScanCapture(context:context),retryHead=epoch,retryRoom=epoch
                let retryMesh=retry.readGeometry(context:context){epoch}
                check(retryMesh==epoch && retry.generation==epoch && retryHead==epoch && retryRoom==epoch,
                      "stable retry captures new context without remaining blocked")
            }
        }
        print("\(checks) scan-capture checks; \(failures) failures. Injected lifecycle interleavings, no ARKit execution.")
        if failures>0 {exit(1)}
    }
}
