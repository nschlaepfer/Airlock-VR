import Foundation
import simd
@main enum RoomScanRefreshTests {
    static var checks=0
    static func check(_ value:Bool,_ why:String){checks+=1;if !value{fatalError(why)}}
    static func quad(_ a:SIMD3<Float>,_ b:SIMD3<Float>,_ c:SIMD3<Float>,_ d:SIMD3<Float>)->[KleptonRoomTriangle] {
        [KleptonRoomTriangle(a,b,c)!,KleptonRoomTriangle(a,c,d)!]
    }
    static func main() {
        let floor=quad(SIMD3(-3,0,-2),SIMD3(3,0,-2),SIMD3(3,0,2),SIMD3(-3,0,2))
        let desk=quad(SIMD3(0.5,0.75,-0.5),SIMD3(1.5,0.75,-0.5),SIMD3(1.5,0.75,0.5),SIMD3(0.5,0.75,0.5))
        var refresh=KleptonRoomScanPosition()
        let overDesk=SIMD3<Float>(1,1.6,0),clear=SIMD3<Float>(2.2,1.6,0)
        check(refresh.needsRefresh(overDesk),"first scan is required")
        refresh.began(at:overDesk)
        check(KleptonRoomMeshMap(floors:floor,obstacles:desk,head:overDesk)==nil,"reproduce failed scan whose head is over furniture")
        check(!refresh.needsRefresh(overDesk),"unchanged failed seed does not repeat expensive mapping")
        check(refresh.needsRefresh(clear),"sideways movement retries even at exactly the same height and with no new mesh events")
        refresh.began(at:clear)
        let recovered=KleptonRoomMeshMap(floors:floor,obstacles:desk,head:clear)
        check(recovered != nil && recovered!.floorClearance(at:clear,radius:0.14)>0.2,"same observed geometry recovers from clear seed without relaunch or redraw")
        check(!refresh.needsRefresh(clear+SIMD3(0.02,0.01,0.02)),"ordinary head jitter does not rebuild the room")
        check(refresh.needsRefresh(clear+SIMD3(0,-0.3,0)),"crouching refreshes height-dependent coverage")
        check(refresh.needsRefresh(clear+SIMD3(0,0,0.3)),"forward movement refreshes as well as lateral movement")
        check(!refresh.needsRefresh(SIMD3(.nan,1,0)),"invalid pose cannot schedule a geometry build")
        for hz in [60.0,90.0,120.0] {
            var one=KleptonRoomHeadMotion(),stereo=KleptonRoomHeadMotion(),opacity=KleptonRoomOpacity()
            var previous:Float=0
            for i in 0..<60 {
                let time=1+Double(i)/hz,head=SIMD3<Float>(Float(Double(i)/hz),1.6,0)
                let a=one.update(position:head,at:time,context:1),b=stereo.update(position:head,at:time,context:1)
                check(simd_distance(a,b)<0.00001,"single-view and stereo velocity remain equivalent")
                for _ in 0..<3 {check(stereo.update(position:head,at:time,context:1)==b,"repeat eye/capture sample cannot damp prediction")}
                let alpha=opacity.update(1,at:time,context:1)
                check(opacity.update(1,at:time,context:1)==alpha,"repeat presentation time cannot brighten the second eye")
                check(alpha>=previous,"recovery stays monotonic");previous=alpha
            }
            check(one.update(position:SIMD3(5,1.6,0),at:3,context:2) == .zero,"new room origin cannot create a velocity spike")
            check(one.update(position:SIMD3(.nan,1,0),at:3.01,context:2) == .zero,"invalid position cancels prediction")
            check(one.update(position:.zero,at:3.02,context:2) == .zero,"first valid sample after invalid data starts fresh")
            _=one.update(position:SIMD3(0.01,0,0),at:3.03,context:2)
            check(one.update(position:.zero,at:2,context:2) == .zero,"backwards clocks cannot extrapolate movement")
        }
        print("\(checks) scan retry/stereo motion checks passed; no physical scan accuracy claimed.")
    }
}
