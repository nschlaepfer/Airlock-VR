import Foundation
import simd
@main enum RoomAreaTests {
    static var checks=0
    static func check(_ ok:Bool,_ why:String){checks+=1;if !ok{fatalError(why)}}
    static func transform(_ p:SIMD3<Float>,_ yaw:Float)->simd_float4x4 {
        var m=simd_float4x4(simd_quatf(angle:yaw,axis:SIMD3(0,1,0)));m[3]=SIMD4(p,1);return m
    }
    static func main(){
        for yaw:Float in [0,0.5,1.57,3.1] {
            let floor=transform(SIMD3(2,.zero,-3),yaw)
            let head=floor*transform(SIMD3(0,1.6,0),0)
            guard let area=KleptonRoomArea.placement(head:head,floor:floor,extent:SIMD2(2,2)) else{fatalError("valid floor rejected")}
            check(abs(area.clearance(at:SIMD3(head[3].x,head[3].y,head[3].z))! - 0.762)<0.0001,"five-foot square has correct half width")
            let p=area.worldFromArea*SIMD4<Float>(0.7,1.4,0,1)
            check(abs(area.clearance(at:SIMD3(p.x,p.y,p.z))! - 0.062)<0.0001,"near edge clearance is physical metres")
            check(area.warningOpacity(at:SIMD3(p.x,p.y,p.z))! > 0.6,"near-edge cue is visible")
            let outside=area.worldFromArea*SIMD4<Float>(0.9,1.4,0.9,1)
            check(area.clearance(at:SIMD3(outside.x,outside.y,outside.z))! < 0,"corner outside square is outside")
            for i in 0..<4 {check(abs(simd_distance(area.corners[i],area.corners[(i+1)%4])-1.524)<0.0001,"each side remains five feet")}
            let rebase=transform(SIMD3(-7,0.4,5),-1.1)
            let rebased=KleptonRoomArea(worldFromArea:rebase*area.worldFromArea)!
            let newPoint=rebase*p
            check(abs(rebased.clearance(at:SIMD3(newPoint.x,newPoint.y,newPoint.z))! - area.clearance(at:SIMD3(p.x,p.y,p.z))!)<0.0001,
                  "coordinate recentering cannot move the physical boundary relative to the wearer")
            check(KleptonRoomArea.placement(head:head,floor:floor,extent:SIMD2(1.5,3))==nil,"undersized detected floor cannot be confirmed")
            check(KleptonRoomArea.placement(head:head*transform(SIMD3(0.5,0,0),0),floor:floor,extent:SIMD2(2,2))==nil,"whole square must fit the detected plane")
            var stable=KleptonRoomPlacementStability(),ready=false
            for i in 0..<20 {ready=stable.update(area,at:Double(i)/30)}
            check(ready,"steady preview becomes confirmable")
            check(!stable.update(area,at:1.2),"render gap resets confirmation")
            check(!stable.update(nil,at:1.21),"missing floor resets confirmation")
            var moving=KleptonRoomPlacementStability()
            for i in 0..<30 {
                let moved=KleptonRoomArea(worldFromArea:area.worldFromArea*transform(SIMD3(Float(i)*0.01,0,0),0))!
                check(!moving.update(moved,at:Double(i)/30),"walking preview must not confirm")
            }
        }
        var invalid=matrix_identity_float4x4;invalid[0].x=2
        check(KleptonRoomArea(worldFromArea:invalid)==nil,"scaling is not a physical room transform")
        invalid=matrix_identity_float4x4;invalid[0].x = -1
        check(KleptonRoomArea(worldFromArea:invalid)==nil,"reflection rejected")
        invalid=matrix_identity_float4x4;invalid[3].z = .nan
        check(KleptonRoomArea(worldFromArea:invalid)==nil,"nonfinite room rejected")
        let tilt=simd_float4x4(simd_quatf(angle:.pi/2,axis:SIMD3(1,0,0)))
        check(KleptonRoomArea(worldFromArea:tilt)==nil,"wall cannot be a floor")
        // Actual visionOS extent convention: width/height span XY, normal Z.
        // The old path passed this matrix directly to the XZ floor routine.
        for yaw:Float in [0,0.6,2.1] {for height:Float in [-0.4,0,0.3] {for sign:Float in [-1,1] {
            let floor=transform(SIMD3(2,height,-3),yaw)
            let extent=floor*simd_float4x4(simd_quatf(angle:sign * .pi/2,axis:SIMD3(1,0,0)))
            let head=floor*transform(SIMD3(0.2,1.6,-0.1),0.3)
            check(KleptonRoomArea.floorPreview(head:head,floor:extent)==nil,"legacy XY-as-XZ path reproduces detected floor with no preview")
            guard case .success(let area)=KleptonRoomArea.detectedFloorPreview(head:head,worldFromExtent:extent) else{fatalError("visionOS floor extent rejected")}
            check(abs(area.worldFromArea[3].y-height)<0.0001,"converted extent keeps physical floor height")
            check(area.worldFromArea[1].y>0.999,"either extent winding produces an upward floor frame")
            check(abs(area.worldFromArea[3].x-head[3].x)<0.0001 && abs(area.worldFromArea[3].z-head[3].z)<0.0001,"square centres beneath the current head")
            for corner in area.corners {
                let local=extent.inverse*SIMD4(corner,1)
                check(abs(local.z)<0.0001,"square corners lie on the detected XY extent plane")
            }
            let id=UUID();var draft=KleptonRoomPlacementDraft()
            check(draft.place(area,on:id,worldFromFloor:floor),"converted preview can be locked to its plane anchor")
            let rebase=transform(SIMD3(-3,0.2,1),0.5)
            let moved=draft.area(on:id,worldFromFloor:rebase*floor)!
            check(simd_distance(moved.corners[0],SIMD3((rebase*SIMD4(area.corners[0],1)).x,(rebase*SIMD4(area.corners[0],1)).y,(rebase*SIMD4(area.corners[0],1)).z))<0.0001,"extent conversion preserves coherent anchor rebasing")
        }}}
        let head=transform(SIMD3(0,1.6,0),0)
        if case .failure(.notHorizontal)=KleptonRoomArea.detectedFloorPreview(head:head,worldFromExtent:matrix_identity_float4x4) {check(true,"vertical extent is rejected")} else{check(false,"wall extent must not become floor")}
        if case .failure(.invalidFloor)=KleptonRoomArea.detectedFloorPreview(head:head,worldFromExtent:invalid) {check(true,"invalid extent is diagnosed")} else{check(false,"invalid extent should be diagnosed")}
        let horizontal=simd_float4x4(simd_quatf(angle:-.pi/2,axis:SIMD3(1,0,0)))
        if case .failure(.headHeight)=KleptonRoomArea.detectedFloorPreview(head:matrix_identity_float4x4,worldFromExtent:horizontal) {check(true,"floor-height mismatch is diagnosed")} else{check(false,"floor-height mismatch should be diagnosed")}
        print("\(checks) room-area geometry/stability checks passed; no physical calibration claimed.")
    }
}
