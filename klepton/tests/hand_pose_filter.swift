import Foundation
import simd
@main struct Test {
    static func main() {
        let axis=SIMD3<Float>(0,1,0), origin=SIMD3<Float>.zero
        func q(_ a:Float)->simd_quatf {simd_quatf(angle:a,axis:axis)}
        var f=KleptonHandPoseFilter(), raw:Float=0, filtered:Float=0
        for amplitude: Float in [0.012, 0.05] {
            f.reset();raw=0;filtered=0
            for i in 0..<180 {
                let a:Float=i%2==0 ? amplitude : -amplitude
                let v=f.update(position:origin,orientation:q(a),pinchClosing:false,gripping:false,at:Double(i)/90)!
                if i>30 {raw+=a*a;filtered+=v.orientation.angle*v.orientation.angle}
            }
            print("Stationary jitter amplitude \(amplitude): variance ratio \(filtered/raw)")
            if filtered >= raw*0.25 {print("FAIL: high-frequency noise defeats control-pose smoothing");exit(1)}
        }
        f.reset()
        for i in 0..<90 {
            let a=Float(i)/90 * .pi/2
            let v=f.update(position:origin,orientation:q(a),pinchClosing:false,gripping:false,at:Double(i)/90)!
            precondition(abs(v.orientation.angle-a)<0.04,"Smoothing added excessive lag to a deliberate turn")
        }
        f.reset()
        _=f.update(position:origin,orientation:q(0),pinchClosing:false,gripping:false,at:0)
        let latched=f.update(position:SIMD3(0.004,0,0),orientation:q(0.05),pinchClosing:true,gripping:false,at:0.01)!
        precondition(latched.orientation.angle<0.001,"Pinch onset steered the selection ray")
        precondition(latched.position == origin,"Small pinch-onset translation moved the selection ray")
        var latest=latched
        for i in 2...30 {latest=f.update(position:origin,orientation:q(0.05),pinchClosing:true,gripping:false,at:Double(i)/100)!}
        precondition(abs(latest.orientation.angle-0.05)<0.005,"Held pinch locked aim indefinitely")
        f.reset();_=f.update(position:origin,orientation:q(0),pinchClosing:false,gripping:true,at:0)
        let gripping=f.update(position:origin,orientation:q(0.3),pinchClosing:true,gripping:true,at:0.01)!
        precondition(gripping.orientation.angle>0.1,"Weapon grip unexpectedly latched the ray")
        let recovered=f.update(position:SIMD3(1,0,0),orientation:q(0.7),pinchClosing:false,gripping:false,at:1)!
        precondition(recovered.position.x==1 && abs(recovered.orientation.angle-0.7)<0.001,"Tracking-gap reset retained stale pose")
        precondition(f.update(position:SIMD3(.nan,0,0),orientation:q(0),pinchClosing:false,gripping:false,at:2)==nil)
        for rate in [60,90,120] {
            f.reset()
            var largestAngleError:Float=0,largestPositionError:Float=0
            for i in 0..<rate*2 {
                let t=Float(i)/Float(rate)
                let result=f.update(position:SIMD3(t*0.5,0,0),orientation:q(t * .pi/2),
                                    pinchClosing:false,gripping:false,at:Double(t))!
                let delta=result.orientation.inverse*q(t * .pi/2)
                largestAngleError=max(largestAngleError,abs(delta.angle))
                largestPositionError=max(largestPositionError,abs(result.position.x-t*0.5))
            }
            let angularLag=largestAngleError/(.pi/2)*1000,linearLag=largestPositionError/0.5*1000
            print("Scripted \(rate) Hz motion: maximum equivalent angular lag \(angularLag) ms, linear lag \(linearLag) ms")
            precondition(angularLag<25 && linearLag<20,"Filtering exceeded the scripted motion lag budget")
        }
        f.reset();_=f.update(position:origin,orientation:q(0),pinchClosing:false,gripping:false,at:0)
        _=f.update(position:origin,orientation:q(0.03),pinchClosing:true,gripping:false,at:0.01)
        let intentional=f.update(position:origin,orientation:q(0.2),pinchClosing:true,gripping:false,at:0.03)!
        precondition(intentional.orientation.angle>0.05,"Deliberate aim movement stayed locked during the pinch latch")
        for reason in 0..<4 {
            f.reset();_=f.update(position:origin,orientation:q(0),pinchClosing:false,gripping:false,at:0)
            _=f.update(position:origin,orientation:q(0.03),pinchClosing:true,gripping:false,at:0.01)
            let moved=f.update(position:SIMD3(reason == 0 ? 0.03 : 0.006,0,0),orientation:q(0.08),
                pinchClosing:reason != 1,gripping:reason == 2,at:reason == 3 ? 0.3 : 0.03)!
            precondition(moved.position.x>0,"Translation, release, grip or gap failed to release the latch")
        }
        f.reset();_=f.update(position:origin,orientation:q(0.02),pinchClosing:false,gripping:false,at:0)
        _=f.update(position:origin,orientation:q(0.03),pinchClosing:true,gripping:false,at:0.01)
        let antipodal=simd_quatf(vector:-q(0.03).vector)
        let still=f.update(position:origin,orientation:antipodal,pinchClosing:true,gripping:false,at:0.03)!
        precondition(abs(still.orientation.angle-0.02)<0.001,"Equivalent quaternion sign released the latch")
        print("Hand control pose: jitter, pinch onset, bounded latch, weapon grip, tracking gap and invalid-data checks passed.")
    }
}
