import Foundation
import Metal
import QuartzCore
import simd

// Physical-space grid and a premultiplied-alpha fade to system passthrough.
// The caller restores viewports/amplification after the game's overlay pass.
final class KleptonRoomBoundaryRenderer {
    private let pipeline:MTLRenderPipelineState
    private let fadePipeline:MTLRenderPipelineState
    private let depth:MTLDepthStencilState
    private let keepDepth:MTLDepthStencilState
    private let vertices:MTLBuffer
    private let vertexCount:Int
    private var fade=KleptonBoundaryFade()
    private struct Uniforms {var left:simd_float4x4;var right:simd_float4x4;var color:SIMD4<Float>}
    init(device:MTLDevice,color:MTLPixelFormat,amplification:Int) throws {
        let library=try device.makeLibrary(source:"""
        #include <metal_stdlib>
        using namespace metal;
        struct U {float4x4 left;float4x4 right;float4 color;};
        struct V {float4 position [[position]];float4 color;};
        vertex V room_vertex(uint id [[vertex_id]],uint eye [[amplification_id]],
                             constant float4 *vertices [[buffer(0)]],constant U &u [[buffer(1)]]) {
            V v;v.position=(eye==0?u.left:u.right)*vertices[id];v.color=u.color;return v;
        }
        fragment float4 room_fragment(V v [[stage_in]]) {return v.color;}
        vertex float4 room_fade_vertex(uint id [[vertex_id]]) {
            float2 p=float2((id<<1)&2,id&2);return float4(p*2-1,0,1);
        }
        struct Fade {float4 color [[color(0)]];float depth [[depth(any)]];};
        fragment Fade room_fade_fragment(constant float &opacity [[buffer(0)]]) {
            Fade f;f.color=float4(0,0,0,opacity);f.depth=0;return f;
        }
        """,options:nil)
        let p=MTLRenderPipelineDescriptor()
        p.vertexFunction=library.makeFunction(name:"room_vertex");p.fragmentFunction=library.makeFunction(name:"room_fragment")
        p.colorAttachments[0].pixelFormat=color;p.depthAttachmentPixelFormat = .depth32Float
        p.maxVertexAmplificationCount=amplification
        p.colorAttachments[0].isBlendingEnabled=true
        p.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        p.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        p.colorAttachments[0].sourceAlphaBlendFactor = .one
        p.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipeline=try device.makeRenderPipelineState(descriptor:p)
        p.vertexFunction=library.makeFunction(name:"room_fade_vertex");p.fragmentFunction=library.makeFunction(name:"room_fade_fragment")
        // Scale existing RGB and alpha equally to preserve premultiplied color.
        p.colorAttachments[0].sourceRGBBlendFactor = .zero
        p.colorAttachments[0].destinationRGBBlendFactor = .sourceAlpha
        p.colorAttachments[0].sourceAlphaBlendFactor = .zero
        p.colorAttachments[0].destinationAlphaBlendFactor = .sourceAlpha
        fadePipeline=try device.makeRenderPipelineState(descriptor:p)
        let d=MTLDepthStencilDescriptor();d.depthCompareFunction = .always;d.isDepthWriteEnabled=true
        guard let state=device.makeDepthStencilState(descriptor:d) else {throw NSError(domain:"RoomBoundary",code:1)}
        depth=state;d.isDepthWriteEnabled=false
        guard let kept=device.makeDepthStencilState(descriptor:d) else {throw NSError(domain:"RoomBoundary",code:2)}
        keepDepth=kept
        let h=KleptonRoomArea.side/2,t:Float=0.007,height:Float=1.8
        var points=[SIMD4<Float>]()
        func quad(_ a:SIMD3<Float>,_ b:SIMD3<Float>,_ c:SIMD3<Float>,_ d:SIMD3<Float>) {
            points += [a,b,c,a,c,d].map{SIMD4($0,1)}
        }
        for wall in 0..<4 {
            func p(_ u:Float,_ y:Float,_ inset:Float=0)->SIMD3<Float> {
                switch wall {
                case 0:return SIMD3(u,y,-h+inset)
                case 1:return SIMD3(h-inset,y,u)
                case 2:return SIMD3(u,y,h-inset)
                default:return SIMD3(-h+inset,y,u)
                }
            }
            for i in 0...6 {
                let u = -h+Float(i)*KleptonRoomArea.side/6
                quad(p(u-t,0),p(u+t,0),p(u+t,height),p(u-t,height))
            }
            for i in 0...6 {
                let y=Float(i)*height/6
                quad(p(-h,y-t),p(h,y-t),p(h,y+t),p(-h,y+t))
            }
            quad(p(-h,0.014,-t),p(h,0.014,-t),p(h,0.014,t),p(-h,0.014,t))
        }
        vertexCount=points.count
        guard let buffer=points.withUnsafeBytes({device.makeBuffer(bytes:$0.baseAddress!,length:$0.count,options:.storageModeShared)}) else {
            throw NSError(domain:"RoomBoundary",code:3)
        }
        vertices=buffer
    }
    func fadeGame(_ encoder:MTLRenderCommandEncoder,opacity:Float) {
        var opacity=opacity.isFinite ? min(1,max(0,opacity)):0
        guard opacity<0.999 else{return}
        encoder.setRenderPipelineState(fadePipeline)
        encoder.setDepthStencilState(opacity==0 ? depth:keepDepth)
        encoder.setCullMode(.none)
        encoder.setFragmentBytes(&opacity,length:MemoryLayout<Float>.size,index:0)
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
    }
    @discardableResult func draw(_ encoder:MTLRenderCommandEncoder,area:KleptonRoomArea,
                                  head:SIMD3<Float>,hands:[SIMD3<Float>]=[],viewProjection:[simd_float4x4],at time:Double=CACurrentMediaTime()) -> Bool {
        let warning=KleptonRoomGuard.evaluate(area:area,head:head,hands:hands)
        guard !viewProjection.isEmpty,viewProjection.count<=2 else{return false}
        let opacity=fade.update(warning.wallOpacity,at:time)
        var u=Uniforms(left:viewProjection[0]*area.worldFromArea,
            right:(viewProjection.count>1 ? viewProjection[1]:viewProjection[0])*area.worldFromArea,
            color:SIMD4(1,warning.urgent ? 0.12:0.55,0.05,warning.opacity))
        encoder.setRenderPipelineState(pipeline);encoder.setDepthStencilState(depth);encoder.setCullMode(.none)
        encoder.setVertexBuffer(vertices,offset:0,index:0)
        var drawn=false
        for wall in 0..<4 where opacity[wall]>0.01 {
            u.color=SIMD4(1,warning.wallUrgent[wall]>0 ? 0.12:0.55,0.05,opacity[wall])
            withUnsafeBytes(of:&u){encoder.setVertexBytes($0.baseAddress!,length:$0.count,index:1)}
            encoder.drawPrimitives(type:.triangle,vertexStart:wall*vertexCount/4,vertexCount:vertexCount/4)
            drawn=true
        }
        return drawn
    }
}
