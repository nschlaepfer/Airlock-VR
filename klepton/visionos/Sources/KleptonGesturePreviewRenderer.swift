import Foundation
import Metal
import simd

// Original, illustrative hand geometry only. This never consumes tracking or
// emits controls. Mesh/pipelines are created once; the 38 instances are reused.
final class KleptonGesturePreviewRenderer {
    private let pipeline:MTLRenderPipelineState
    private let depth:MTLDepthStencilState
    private let vertices:MTLBuffer
    private let vertexCount:Int
    private let model=KleptonGesturePreview()
    private struct Uniforms {var left:simd_float4x4;var right:simd_float4x4;var orientation:simd_float4x4;var appearance:SIMD4<Float>}

    init(device:MTLDevice,color:MTLPixelFormat,amplification:Int) throws {
        let library=try device.makeLibrary(source:"""
        #include <metal_stdlib>
        using namespace metal;
        struct U {float4x4 left;float4x4 right;float4x4 orientation;float4 appearance;};
        struct Vertex {float4 position;float4 normal;};
        struct Instance {float4x4 transform;float4 color;};
        struct V {float4 position [[position]];float3 normal;float4 color;};
        vertex V gesture_vertex(uint id [[vertex_id]],uint part [[instance_id]],
                uint eye [[amplification_id]],constant U &u [[buffer(0)]],
                const device Vertex *vertices [[buffer(1)]],constant Instance *instances [[buffer(2)]]) {
            const Vertex meshVertex=vertices[id];const Instance instance=instances[part];
            const float3x3 basis=float3x3(instance.transform[0].xyz,instance.transform[1].xyz,instance.transform[2].xyz);
            // The instances are scaled spheres. Inverse-transpose without a
            // general matrix inverse preserves lighting on thin finger parts.
            const float3 n=meshVertex.normal.xyz/float3(max(dot(basis[0],basis[0]),1e-8f),
                max(dot(basis[1],basis[1]),1e-8f),max(dot(basis[2],basis[2]),1e-8f));
            V v;v.position=(eye==0?u.left:u.right)*instance.transform*meshVertex.position;
            v.normal=(u.orientation*float4(normalize(basis*n),0)).xyz;v.color=instance.color;v.color.a*=u.appearance.x;return v;
        }
        fragment float4 gesture_fragment(V v [[stage_in]]) {
            float3 n=normalize(v.normal);
            const float light=.42f+.58f*max(0.f,dot(n,normalize(float3(-.45f,.65f,1.f))));
            const float rim=.08f*pow(1.f-abs(n.z),2.f);
            return float4((v.color.rgb*light+rim)*v.color.a,v.color.a);
        }
        """,options:nil)
        let p=MTLRenderPipelineDescriptor()
        p.vertexFunction=library.makeFunction(name:"gesture_vertex");p.fragmentFunction=library.makeFunction(name:"gesture_fragment")
        p.colorAttachments[0].pixelFormat=color;p.depthAttachmentPixelFormat = .depth32Float;p.maxVertexAmplificationCount=amplification
        p.colorAttachments[0].isBlendingEnabled=true
        p.colorAttachments[0].sourceRGBBlendFactor = .one;p.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        p.colorAttachments[0].sourceAlphaBlendFactor = .one;p.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipeline=try device.makeRenderPipelineState(descriptor:p)
        // The HUD first writes the backplate depth. Preview parts sit entirely
        // in front and use the compositor's reversed-Z convention for correct
        // finger/palm occlusion, without a second pass or private depth texture.
        let d=MTLDepthStencilDescriptor();d.depthCompareFunction = .greaterEqual;d.isDepthWriteEnabled=true
        guard let depth=device.makeDepthStencilState(descriptor:d) else {throw NSError(domain:"GesturePreview",code:1)}
        self.depth=depth
        let mesh=KleptonGesturePreview.vertices
        vertexCount=mesh.count
        guard let buffer=mesh.withUnsafeBytes({device.makeBuffer(bytes:$0.baseAddress!,length:$0.count,options:.storageModeShared)}) else {
            throw NSError(domain:"GesturePreview",code:2)
        }
        vertices=buffer
        precondition(MemoryLayout<KleptonGesturePreviewInstance>.stride*model.instances.count<=4096)
    }

    func draw(_ encoder:MTLRenderCommandEncoder,kind:KleptonGesturePreviewKind,
              hand:KleptonGesturePreviewHand,time:Double,worldFromPanel:simd_float4x4,
              viewProjection:[simd_float4x4],opacity:Float=1) {
        guard kind != .none,opacity.isFinite,opacity>0,!viewProjection.isEmpty,viewProjection.count<=2 else{return}
        model.update(kind:kind,hand:hand,time:time)
        // The whole animation remains in its inset, in front of the backplate.
        let mirror:Float=hand == .right ? -1:1
        let yaw=simd_quatf(angle:Float(-0.24)*mirror,axis:SIMD3(0,1,0))
        // A side-on finger gun matches the user's pointer-forward/thumb-up
        // gesture. Upright pinches keep middle and ring fingers distinguishable.
        let turn=simd_quatf(angle:kind == .fire ? -Float.pi*0.39*mirror:0,axis:SIMD3(0,0,1))
        var inset=simd_float4x4(turn*yaw)
        inset[0] *= 0.112;inset[1] *= 0.112;inset[2] *= 0.112
        inset[3]=SIMD4(-0.429,0.020,0.12,1)
        let transform=worldFromPanel*inset
        var u=Uniforms(left:viewProjection[0]*transform,right:(viewProjection.count>1 ? viewProjection[1]:viewProjection[0])*transform,orientation:inset,appearance:SIMD4(min(1,opacity),0,0,0))
        encoder.setRenderPipelineState(pipeline);encoder.setDepthStencilState(depth);encoder.setCullMode(.none)
        encoder.setVertexBuffer(vertices,offset:0,index:1)
        withUnsafeBytes(of:&u){encoder.setVertexBytes($0.baseAddress!,length:$0.count,index:0)}
        model.instances.withUnsafeBytes {encoder.setVertexBytes($0.baseAddress!,length:$0.count,index:2)}
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:vertexCount,instanceCount:model.instances.count)
    }
}
