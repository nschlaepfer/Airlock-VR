import Foundation
import simd
@main enum HandMotionDuplicateTests {
    static var passed=0,failed=0
    static func check(_ ok:Bool,_ reason:String){if ok{passed+=1}else{failed+=1;if failed<=12 {print("FAIL: \(reason)")}}}
    static func same(_ a:simd_quatf,_ b:simd_quatf)->Bool {abs(simd_dot(a.vector,b.vector))>0.999999}
    static func main() {
        let axis=SIMD3<Float>(0,1,0)
        for hz in [60.0,90.0,120.0] {
            var single=KleptonHandPoseFilter(),repeated=KleptonHandPoseFilter()
            var referenceMotion=KleptonHandMotion(),repeatedMotion=KleptonHandMotion()
            for i in 0..<120 {
                let t=1+Double(i)/hz,p=SIMD3<Float>(Float(i)/Float(hz)*0.3,0,0)
                let q=simd_quatf(angle:Float(i)/Float(hz)*0.6,axis:axis)
                let a=single.update(position:p,orientation:q,pinchClosing:false,gripping:true,at:t,context:1)!
                let b=repeated.update(position:p,orientation:q,pinchClosing:false,gripping:true,at:t,context:1)!
                let av=referenceMotion.update(position:a.position,orientation:a.orientation,at:t,context:1)
                let bv=repeatedMotion.update(position:b.position,orientation:b.orientation,at:t,context:1)
                check(simd_distance(a.position,b.position)<0.000001 && same(a.orientation,b.orientation),"duplicate samples changed the next distinct filtered pose")
                check(simd_distance(av.linear,bv.linear)<0.00001 && simd_distance(av.angular,bv.angular)<0.00001,"duplicate samples changed the next velocity estimate")
                for sign:Float in [1,-1,1] {
                    let duplicate=repeated.update(position:p,orientation:simd_quatf(vector:q.vector*sign),pinchClosing:false,gripping:true,at:t,context:1)!
                    let v=repeatedMotion.update(position:duplicate.position,orientation:duplicate.orientation,at:t,context:1)
                    check(simd_distance(duplicate.position,b.position)<0.000001 && same(duplicate.orientation,b.orientation),"reusing one pose timestamp bypassed smoothing")
                    check(simd_distance(v.linear,bv.linear)<0.00001 && simd_distance(v.angular,bv.angular)<0.00001,"reusing one pose timestamp erased throw velocity")
                }
            }
        }
        var filter=KleptonHandPoseFilter(),motion=KleptonHandMotion()
        let identity=simd_quatf(angle:0,axis:axis)
        _=filter.update(position:.zero,orientation:identity,pinchClosing:false,gripping:false,at:1)!
        let held=filter.update(position:SIMD3(0.004,0,0),orientation:identity,pinchClosing:true,gripping:false,at:1.01)!
        let duplicated=filter.update(position:SIMD3(0.004,0,0),orientation:identity,pinchClosing:true,gripping:false,at:1.01)!
        check(duplicated.position==held.position,"duplicate cannot defeat the pinch-onset pose latch")
        _=filter.update(position:SIMD3(0.004,0,0),orientation:identity,pinchClosing:false,gripping:false,at:1.01)!
        let released=filter.update(position:SIMD3(0.006,0,0),orientation:identity,pinchClosing:true,gripping:true,at:1.02)!
        check(released.position.x>held.position.x,"control-only release/grip must unlock on the next distinct sample")
        _=motion.update(position:.zero,orientation:identity,at:1,context:1)
        _=motion.update(position:SIMD3(0.01,0,0),orientation:identity,at:1.01,context:1)
        let corrected=motion.update(position:SIMD3(0.02,0,0),orientation:identity,at:1.01,context:1)
        check(corrected.linear == .zero && corrected.angular == .zero,"same-time pose correction has no differentiable velocity")
        let recentered=motion.update(position:SIMD3(2,0,0),orientation:identity,at:1.01,context:2)
        check(recentered.linear == .zero && recentered.angular == .zero,"context replacement must reset even at an equal timestamp")
        let reset=filter.update(position:SIMD3(2,0,0),orientation:identity,pinchClosing:false,gripping:false,at:1.02,context:2)!
        check(reset.position==SIMD3(2,0,0),"room correction must not reuse the duplicate cache")
        check(filter.update(position:SIMD3(.nan,0,0),orientation:identity,pinchClosing:false,gripping:false,at:1.02,context:2)==nil,"invalid data at a repeated timestamp cannot reuse valid history")
        var measured=KleptonHandMotion()
        check(!measured.update(position:.zero,orientation:identity,at:1,context:1).known,"first sample has no measured velocity")
        check(!measured.update(position:.zero,orientation:identity,at:1,context:1).known,"duplicating the first sample cannot establish velocity")
        check(measured.update(position:.zero,orientation:identity,at:1.01,context:1).known,"two stationary observations establish measured zero")
        check(measured.update(position:.zero,orientation:simd_quatf(vector:-identity.vector),at:1.01,context:1).known,"equivalent duplicate retains known motion")
        check(!measured.update(position:.zero,orientation:identity,at:1.01,context:2).known,"new room context invalidates motion even at the same timestamp")
        check(measured.update(position:SIMD3(0.001,0,0),orientation:identity,at:1.02,context:2).known,"fresh samples establish motion after context recovery")
        check(!measured.update(position:SIMD3(0.002,0,0),orientation:identity,at:1.02,context:2).known,"same-time correction has no measured derivative")
        check(!measured.update(position:.zero,orientation:identity,at:2,context:2).known,"large time gap has unknown motion")
        check(!measured.update(position:SIMD3(1,0,0),orientation:identity,at:2.01,context:2).known,"implausible linear jump is not measured zero")
        check(!measured.update(position:SIMD3(1,0,0),orientation:simd_quatf(angle:1,axis:axis),at:2.02,context:2).known,"implausible angular change is unknown")
        check(!measured.update(position:.zero,orientation:simd_quatf(vector:SIMD4(.nan,0,0,1)),at:2.03,context:2).known,"invalid rotation cannot masquerade as stationary")
        check(!measured.update(position:.zero,orientation:identity,at:2.04,context:2).known,"invalid observation reset requires a new pair")
        check(measured.update(position:.zero,orientation:identity,at:2.05,context:2).known,"fresh stationary pair recovers after invalid data")
        measured.reset()
        check(!measured.update(position:.zero,orientation:identity,at:2.06,context:2).known,"explicit tracking reset clears velocity validity")
        print("\(passed) duplicate-pose/motion checks passed, \(failed) failed; synthetic sequences only.")
        if failed>0 {exit(1)}
    }
}
