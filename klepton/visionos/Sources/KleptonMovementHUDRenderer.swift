import Foundation
import Metal
import CoreGraphics
import CoreText
import simd

// A brief, world-positioned input cue. It never paints a valid landing target.
// Textures are prepared once; no font work or texture allocation in the frame loop.
final class KleptonMovementHUDRenderer {
    private let pipeline:MTLRenderPipelineState
    private let depth:MTLDepthStencilState
    private let preview:KleptonGesturePreviewRenderer
    private var textures:[KleptonMovementCue:MTLTexture]=[:]
    private var lastCue:KleptonMovementCue = .quiet
    private var lastContext:UInt64?
    private var placement:simd_float4x4?
    private var previewKind:KleptonGesturePreviewKind = .none
    private var previewHand:KleptonGesturePreviewHand = .right
    private var previewEpoch:Double?
    private var previewLastTime:Double?
    private struct Uniforms {var left:simd_float4x4;var right:simd_float4x4;var progress:SIMD4<Float>}
    init(device:MTLDevice,color:MTLPixelFormat,amplification:Int) throws {
        let library=try device.makeLibrary(source:"""
        #include <metal_stdlib>
        using namespace metal;
        struct U {float4x4 left;float4x4 right;float4 progress;};
        struct V {float4 position [[position]];float2 uv;};
        vertex V movement_vertex(uint id [[vertex_id]],uint eye [[amplification_id]],constant U &u [[buffer(0)]]) {
            const float2 p[6]={float2(-.5,-.5),float2(.5,-.5),float2(.5,.5),float2(-.5,-.5),float2(.5,.5),float2(-.5,.5)};
            V v;v.position=(eye==0?u.left:u.right)*float4(p[id],0,1);v.uv=float2(p[id].x+.5,.5-p[id].y);return v;
        }
        fragment float4 movement_fragment(V v [[stage_in]],texture2d<float> text [[texture(0)]],constant U &u [[buffer(0)]]) {
            constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear);
            float4 c=text.sample(s,v.uv);
            if(u.progress.x>=0 && v.uv.y>.9 && v.uv.y<.96 && v.uv.x>u.progress.y && v.uv.x<u.progress.y+u.progress.z*u.progress.x)
                c=float4(.12,.72,.85,.95);
            return c*u.progress.w;
        }
        """,options:nil)
        let p=MTLRenderPipelineDescriptor()
        p.vertexFunction=library.makeFunction(name:"movement_vertex");p.fragmentFunction=library.makeFunction(name:"movement_fragment")
        p.colorAttachments[0].pixelFormat=color;p.depthAttachmentPixelFormat = .depth32Float;p.maxVertexAmplificationCount=amplification
        p.colorAttachments[0].isBlendingEnabled=true
        p.colorAttachments[0].sourceRGBBlendFactor = .one;p.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        p.colorAttachments[0].sourceAlphaBlendFactor = .one;p.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipeline=try device.makeRenderPipelineState(descriptor:p)
        let d=MTLDepthStencilDescriptor();d.depthCompareFunction = .always;d.isDepthWriteEnabled=true
        guard let depth=device.makeDepthStencilState(descriptor:d) else{throw NSError(domain:"MovementCue",code:1)}
        self.depth=depth
        preview=try KleptonGesturePreviewRenderer(device:device,color:color,amplification:amplification)
        for cue in KleptonMovementCue.allCases where cue != .quiet {
            let instructions=cue.hudLines
            let hasPreview=cue.gesturePreview != .none
            // Keep the original physical text size and reserve a separate
            // inset for the hand. Text never shares pixels with the animation.
            let w=hasPreview ? 1056:768,h=hasPreview ? 224:instructions.isEmpty ? 96:160
            let textStart=hasPreview ? 244:16,textEnd=w-16
            guard let context=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue),
                  let data=context.data else{throw NSError(domain:"MovementCue",code:2)}
            context.setFillColor(CGColor(gray:0.045,alpha:0.86))
            context.addPath(CGPath(roundedRect:CGRect(x:0,y:0,width:w,height:h),cornerWidth:22,cornerHeight:22,transform:nil));context.fillPath()
            func drawLine(_ text:String,font:String,size:CGFloat,gray:CGFloat,y:CGFloat,start:Int?=nil,end:Int?=nil) {
                let lo=start ?? textStart,hi=end ?? textEnd
                func line(_ size:CGFloat)->CTLine {
                    let attributes:[NSAttributedString.Key:Any]=[
                        NSAttributedString.Key(kCTFontAttributeName as String):CTFontCreateWithName(font as CFString,size,nil),
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String):CGColor(gray:gray,alpha:1)]
                    return CTLineCreateWithAttributedString(NSAttributedString(string:text,attributes:attributes))
                }
                var textLine=line(size),width=CTLineGetTypographicBounds(textLine,nil,nil,nil)
                // Static strings are fitted once, never laid out per frame.
                if width>Double(hi-lo) {textLine=line(size*CGFloat(Double(hi-lo)/width));width=CTLineGetTypographicBounds(textLine,nil,nil,nil)}
                context.textPosition=CGPoint(x:Double(lo)+(Double(hi-lo)-width)/2,y:y)
                CTLineDraw(textLine,context)
            }
            if hasPreview {
                context.setStrokeColor(CGColor(gray:0.65,alpha:0.22));context.setLineWidth(1)
                context.move(to:CGPoint(x:228,y:24));context.addLine(to:CGPoint(x:228,y:h-24));context.strokePath()
                drawLine("EXAMPLE",font:"HelveticaNeue-Medium",size:13,gray:0.64,y:16,start:12,end:228)
            }
            drawLine(cue.title,font:"HelveticaNeue-Medium",size:30,gray:1,y:hasPreview ? 146:instructions.isEmpty ? 33:110)
            for (i,line) in instructions.enumerated() {
                drawLine(line,font:"HelveticaNeue",size:24,gray:0.82,y:(hasPreview ? 100:64)-CGFloat(i)*28)
            }
            let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:false)
            desc.usage = .shaderRead;desc.storageMode = .shared
            guard let texture=device.makeTexture(descriptor:desc) else{throw NSError(domain:"MovementCue",code:3)}
            texture.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:data,bytesPerRow:w*4)
            textures[cue]=texture
        }
    }
    @discardableResult func draw(_ encoder:MTLRenderCommandEncoder,frame:KleptonMovementFrame,
                                  rawDevice:simd_float4x4,viewProjection:[simd_float4x4],context:UInt64)->Bool {
        let cue=frame.hudCue,opacity=frame.hudOpacity
        guard cue != .quiet,opacity>0,let texture=textures[cue],!viewProjection.isEmpty,viewProjection.count<=2,
              KleptonRoomArea.rigid(rawDevice) else{placement=nil;lastCue = .quiet;previewEpoch=nil;previewLastTime=nil;return false}
        let kind=cue.gesturePreview
        if previewEpoch==nil || previewKind != kind || previewHand != frame.gesturePreviewHand || context != lastContext ||
            (previewLastTime.map{frame.time<$0} ?? false) {
            previewEpoch=frame.time.isFinite ? frame.time:0
        }
        previewKind=kind;previewHand=frame.gesturePreviewHand
        if frame.time.isFinite {previewLastTime=frame.time}
        if placement==nil || cue != lastCue || context != lastContext {
            var offset=matrix_identity_float4x4;offset[3]=SIMD4(0,-0.24,-1.4,1)
            placement=rawDevice*offset;lastCue=cue;lastContext=context
        }
        let width:Float=kind == .none ? 0.8:1.1
        var scale=matrix_identity_float4x4;scale[0].x=width;scale[1].y=width*Float(texture.height)/Float(texture.width)
        let model=placement!*scale
        let progressStart:Float=kind == .none ? 0.03:244.0/1056.0
        var u=Uniforms(left:viewProjection[0]*model,right:(viewProjection.count>1 ? viewProjection[1]:viewProjection[0])*model,
            progress:SIMD4(cue == .hold ? frame.progress:-1,progressStart,0.97-progressStart,opacity))
        encoder.setRenderPipelineState(pipeline);encoder.setDepthStencilState(depth);encoder.setCullMode(.none)
        withUnsafeBytes(of:&u){encoder.setVertexBytes($0.baseAddress!,length:$0.count,index:0);encoder.setFragmentBytes($0.baseAddress!,length:$0.count,index:0)}
        encoder.setFragmentTexture(texture,index:0)
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:6)
        if kind != .none {
            let elapsed=frame.time.isFinite ? max(0,frame.time-(frame.hudHelp?.beganAt ?? previewEpoch ?? frame.time)):0
            // One example, then rest while fading. Never loop a lesson simply
            // because an old event remains in a frame snapshot.
            let animationTime=min(elapsed,KleptonGesturePreview.duration-0.0001)
            preview.draw(encoder,kind:kind,hand:frame.gesturePreviewHand,time:animationTime,worldFromPanel:placement!,viewProjection:viewProjection,opacity:opacity)
        }
        return true
    }
}
