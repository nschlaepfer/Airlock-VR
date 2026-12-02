import Foundation
import RealityKit
import simd

// A native skin/material loader shared by visionOS and the host asset check.
// It consumes only the reviewed original glove assets, never a game model.
@MainActor final class KleptonStartupGloveModel {
    enum Error:Swift.Error {case unavailable,modelContract}
    let root:Entity
    let model:ModelEntity
    let rig:KleptonStartupGloveRig
    private var fitting:KleptonStartupGloveFit
    var hasMeasuredJointFit:Bool {fitting.measurement != nil}
    private init(root:Entity,model:ModelEntity,rig:KleptonStartupGloveRig) {
        self.root=root;self.model=model;self.rig=rig;fitting = .init(rig:rig);root.isEnabled=false
    }
    static func loadPair(directory:URL) async throws->[KleptonStartupGloveHand:KleptonStartupGloveModel] {
        let metadata=directory.appendingPathComponent("startup-glove-rig-v1.json")
        let document=try await Task.detached(priority:.userInitiated) {
            let data=try Data(contentsOf:metadata)
            guard data.count<=256*1024 else{throw Error.modelContract}
            return try JSONDecoder().decode(KleptonStartupGloveRig.Document.self,from:data)
        }.value
        let base=try await TextureResource(contentsOf:directory.appendingPathComponent("black-glove-basecolor-v1.png"),
            options:.init(semantic:.color))
        let rough=try await TextureResource(contentsOf:directory.appendingPathComponent("black-glove-roughness-v1.png"),
            options:.init(semantic:.scalar))
        var material=PhysicallyBasedMaterial()
        material.baseColor = .init(texture:.init(base))
        material.roughness = .init(scale:0.7,texture:.init(rough))
        material.metallic = .init(floatLiteral:0)
        var result=[KleptonStartupGloveHand:KleptonStartupGloveModel]()
        for hand in KleptonStartupGloveHand.allCases {
            try Task.checkCancellation()
            let rig=try document.rig(hand)
            let root=try await Entity(contentsOf:directory.appendingPathComponent(rig.asset))
            var skinned=[ModelEntity]()
            func inspect(_ entity:Entity)throws {
                // Export contract is metres/Y-up with no hidden axis/scale
                // conversion between model and authored bind coordinates.
                guard KleptonStartupGloveRig.close(entity.transform.matrix,matrix_identity_float4x4) else {throw Error.modelContract}
                entity.components.remove(CollisionComponent.self)
                entity.components.remove(InputTargetComponent.self)
                if let model=entity as? ModelEntity,!model.jointNames.isEmpty {skinned.append(model)}
                for child in entity.children {try inspect(child)}
            }
            try inspect(root)
            guard skinned.count==1,let model=skinned.first,model.jointNames==rig.jointNames,
                  model.jointTransforms.count==rig.jointNames.count else {throw Error.modelContract}
            model.model?.materials=[material]
            result[hand] = .init(root:root,model:model,rig:rig)
        }
        return result
    }
    @discardableResult func apply(points:[SIMD3<Float>],directlyTracked:[Bool],observedAt:Double,now:Double)->Bool {
        guard let fitted=fitting.update(points:points,directlyTracked:directlyTracked,anchorTracked:true,observedAt:observedAt,now:now),
              let pose=rig.pose(fitted.points,palmScale:fitted.palmScale) else {root.isEnabled=false;return false}
        root.transform=Transform(matrix:pose.modelTransform)
        model.jointTransforms=pose.jointTransforms.map{Transform(matrix:$0)}
        root.isEnabled=true
        return true
    }
    func hide() {root.isEnabled=false;fitting.trackingLost()}
    func resetFit() {fitting.resetSession()}
}
