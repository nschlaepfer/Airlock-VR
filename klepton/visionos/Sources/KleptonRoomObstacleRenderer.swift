import Foundation
import Metal
import simd

// Quiet physical surface markers. One instanced draw, no per-frame textures.
final class KleptonRoomObstacleRenderer {
    private let pipeline:MTLRenderPipelineState,depth:MTLDepthStencilState
    private struct Uniforms {var left:simd_float4x4;var right:simd_float4x4;var horizontal:SIMD4<Float>;var vertical:SIMD4<Float>}
    init(device:MTLDevice,color:MTLPixelFormat,amplification:Int) throws {
        let library=try device.makeLibrary(source:"""
        #include <metal_stdlib>
        using namespace metal;
        struct U {float4x4 left;float4x4 right;float4 horizontal;float4 vertical;};
        struct V {float4 position [[position]];float2 uv;float alpha;};
        vertex V obstacle_vertex(uint id [[vertex_id]],uint instance [[instance_id]],uint eye [[amplification_id]],
                                 constant U &u [[buffer(0)]],constant float4 *points [[buffer(1)]]) {
            const float2 p[6]={float2(-1,-1),float2(1,-1),float2(1,1),float2(-1,-1),float2(1,1),float2(-1,1)};
            float4 marker=points[instance];
            float3 world=marker.xyz+(u.horizontal.xyz*p[id].x+u.vertical.xyz*p[id].y)*.035;
            V v;v.position=(eye==0?u.left:u.right)*float4(world,1);v.uv=p[id];v.alpha=marker.w;return v;
        }
        fragment float4 obstacle_fragment(V v [[stage_in]]) {
            float a=(1-smoothstep(.15,1.0,length(v.uv)))*v.alpha;
            return float4(float3(.28,.76,.8)*a,a);
        }
        """,options:nil)
        let p=MTLRenderPipelineDescriptor();p.vertexFunction=library.makeFunction(name:"obstacle_vertex");p.fragmentFunction=library.makeFunction(name:"obstacle_fragment")
        p.colorAttachments[0].pixelFormat=color;p.depthAttachmentPixelFormat = .depth32Float;p.maxVertexAmplificationCount=amplification
        p.colorAttachments[0].isBlendingEnabled=true
        p.colorAttachments[0].sourceRGBBlendFactor = .one;p.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        p.colorAttachments[0].sourceAlphaBlendFactor = .one;p.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipeline=try device.makeRenderPipelineState(descriptor:p)
        let d=MTLDepthStencilDescriptor();d.depthCompareFunction = .always;d.isDepthWriteEnabled=false
        guard let state=device.makeDepthStencilState(descriptor:d) else{throw NSError(domain:"RoomAwareness",code:1)};depth=state
    }
    @discardableResult func draw(_ encoder:MTLRenderCommandEncoder,map:KleptonRoomMeshMap,head:SIMD3<Float>,
                                  hands:[SIMD3<Float>],rawDevice:simd_float4x4,viewProjection:[simd_float4x4])->Bool {
        guard KleptonRoomArea.rigid(rawDevice),!viewProjection.isEmpty,viewProjection.count<=2 else{return false}
        var points=[SIMD4<Float>]()
        func add(_ p:SIMD3<Float>,_ alpha:Float) {
            guard alpha>0.015,points.count<32,!points.contains(where:{simd_distance(SIMD3($0.x,$0.y,$0.z),p)<0.075}) else{return}
            points.append(SIMD4(p,min(0.28,alpha)))
        }
        for p in [head,head+SIMD3(0.12,0,0),head-SIMD3(0.12,0,0)] {
            if let hit=map.nearestSurface(to:p,within:0.65) {add(hit.point,0.28*max(0,1-(hit.distance-0.14)/0.45))}
        }
        for p in hands {
            if let hit=map.nearestSurface(to:p,within:0.4) {add(hit.point,0.22*max(0,1-(hit.distance-0.06)/0.25))}
        }
        if map.floorClearance(at:head,radius:0.14)<0.45 {
            for p in map.previewPoints where abs(p.y-map.floorHeight)<0.06 && simd_distance(SIMD2(p.x,p.z),SIMD2(head.x,head.z))<0.8 {add(p,0.18)}
        }
        guard !points.isEmpty else{return false}
        var u=Uniforms(left:viewProjection[0],right:viewProjection.count>1 ? viewProjection[1]:viewProjection[0],horizontal:rawDevice[0],vertical:rawDevice[1])
        encoder.setRenderPipelineState(pipeline);encoder.setDepthStencilState(depth);encoder.setCullMode(.none)
        withUnsafeBytes(of:&u){encoder.setVertexBytes($0.baseAddress!,length:$0.count,index:0)}
        points.withUnsafeBytes{encoder.setVertexBytes($0.baseAddress!,length:$0.count,index:1)}
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:6,instanceCount:points.count)
        return true
    }
}
