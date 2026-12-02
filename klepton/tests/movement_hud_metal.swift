import Foundation
import Metal
import simd
import CoreGraphics
import ImageIO

// Host raster evidence, not physical readability or gameplay acceptance.
// Usage: movement-hud out.png [aim|empty|magazine|fire|cancel-preview] [seconds] [left|right] [stereo|mono] [--frames]
@main enum MovementHUDMetalTest {
    static let width=1280,height=384
    static func writePNG(_ bytes:[UInt8],path:String) {
        let data=Data(bytes) as CFData,provider=CGDataProvider(data:data)!
        let image=CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:width*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue),provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
        let out=CGImageDestinationCreateWithURL(URL(fileURLWithPath:path) as CFURL,"public.png" as CFString,1,nil)!
        CGImageDestinationAddImage(out,image,nil);precondition(CGImageDestinationFinalize(out))
    }
    static func main() throws {
        let args=CommandLine.arguments
        let requested=args.count>2 ? args[2]:"aim"
        let time=args.count>3 ? Double(args[3]) ?? 0:0
        let hand:KleptonGesturePreviewHand=args.count>4 && args[4]=="left" ? .left:.right
        let stereo=args.count>5 && args[5]=="stereo"
        let device=MTLCreateSystemDefaultDevice()!,queue=device.makeCommandQueue()!
        let eyes=stereo ? 2:1
        precondition(device.supportsVertexAmplificationCount(eyes))
        let renderer=try KleptonMovementHUDRenderer(device:device,color:.bgra8Unorm,amplification:eyes)
        let direct=try KleptonGesturePreviewRenderer(device:device,color:.bgra8Unorm,amplification:eyes)
        let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:width,height:height,mipmapped:false)
        if stereo {desc.textureType = .type2DArray;desc.arrayLength=2}
        desc.usage = .renderTarget;desc.storageMode = .shared
        let texture=device.makeTexture(descriptor:desc)!
        desc.pixelFormat = .depth32Float;desc.storageMode = .private
        let depth=device.makeTexture(descriptor:desc)!
        let cue:KleptonMovementCue=["mode":.chooseTeleportMode,"preparing":.gamePreparing,"fingers":.showFingers,"aim":.aim,"ready":.ready,"hold":.hold,"floor":.roomFloorMissing,"space":.roomSpaceMissing,"scan":.boundaryUnavailable,"renderer":.roomDisplayUnavailable,"paused":.paused,"magazine":.magazineSeated,"empty":.chamberEmpty,"fire":.roundChambered,"position":.positionLost,"pointer":.teleportPointerBent,"timing":.teleportTimingLost,"engine":.teleportEngineInterrupted,"posture":.teleportPostureLost,"short":.teleportShortAim,"context":.teleportContextChanged][requested] ?? .teleportHandLost
        // Reversed-Z, as in the immersive compositor. A deliberately offset
        // second eye makes an accidental left-matrix reuse detectable.
        let projection=simd_float4x4(SIMD4(1.65,0,0,0),SIMD4(0,5.9,0,0),SIMD4(0,0,0.1,0),SIMD4(0,1.416,0.65,1))
        var right=projection;right[3].x += 0.04
        let views=stereo ? [projection,right]:[projection]
        // This is an explicit example-gallery fixture, not the runtime trouble
        // policy. It deliberately grants a help presentation so every original
        // gesture can still be visually inspected; policy tests verify that
        // ordinary gameplay never grants these presentations automatically.
        func exampleFrame(_ at:Double,_ quiet:Bool=false)->KleptonMovementFrame {
            var frame=KleptonMovementFrame(cue:quiet ? .quiet:cue)
            frame.time=at.truncatingRemainder(dividingBy:KleptonGesturePreview.duration)
            frame.gesturePreviewHand=hand;frame.progress=0.6
            if !quiet {frame.hudHelp = .init(cue:cue,beganAt:0)}
            return frame
        }
        func render(_ at:Double,quiet:Bool=false,context:UInt64=1)->[[UInt8]] {
            let pass=MTLRenderPassDescriptor();pass.colorAttachments[0].texture=texture
            pass.colorAttachments[0].loadAction = .clear;pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor=MTLClearColor(red:0.015,green:0.02,blue:0.027,alpha:1)
            pass.depthAttachment.texture=depth;pass.depthAttachment.loadAction = .clear;pass.depthAttachment.clearDepth=0
            if stereo {pass.renderTargetArrayLength=2}
            let cmd=queue.makeCommandBuffer()!,enc=cmd.makeRenderCommandEncoder(descriptor:pass)!
            let viewport=MTLViewport(originX:0,originY:0,width:Double(width),height:Double(height),znear:0,zfar:1)
            if stereo {
                enc.setViewports([viewport,viewport])
                var mapping=[MTLVertexAmplificationViewMapping(viewportArrayIndexOffset:0,renderTargetArrayIndexOffset:0),MTLVertexAmplificationViewMapping(viewportArrayIndexOffset:1,renderTargetArrayIndexOffset:1)]
                enc.setVertexAmplificationCount(2,viewMappings:&mapping)
            } else {enc.setViewport(viewport)}
            if requested=="cancel-preview" && !quiet {
                var panel=matrix_identity_float4x4;panel[3]=SIMD4(0.429,-0.24,-1.4,1)
                direct.draw(enc,kind:.teleportCancel,hand:hand,time:at,worldFromPanel:panel,viewProjection:views)
            } else {
                let frame=exampleFrame(at,quiet)
                let didDraw=renderer.draw(enc,frame:frame,rawDevice:matrix_identity_float4x4,viewProjection:views,context:context)
                precondition(didDraw != quiet)
            }
            enc.endEncoding();cmd.commit();cmd.waitUntilCompleted();precondition(cmd.status == .completed)
            return (0..<eyes).map {eye in
                var bytes=[UInt8](repeating:0,count:width*height*4)
                texture.getBytes(&bytes,bytesPerRow:width*4,bytesPerImage:width*height*4,from:MTLRegionMake2D(0,0,width,height),mipmapLevel:0,slice:eye)
                return bytes
            }
        }
        let quiet=render(0,quiet:true)[0]
        precondition(!stride(from:0,to:quiet.count,by:4).contains{quiet[$0]>30 || quiet[$0+1]>30 || quiet[$0+2]>30},"quiet cue must have no text or hand")
        _=render(0) // Establish a cue epoch, then inspect the requested loop stage.
        let image=render(time),bytes=image[0]
        let standalone=requested=="cancel-preview"
        let preview=standalone || cue.gesturePreview != .none
        let textStart=preview ? 330:0
        let brightText=(0..<height).reduce(0) {count,y in
            count+(textStart..<width).filter{x in let o=(y*width+x)*4;return bytes[o]>120 && bytes[o+1]>120 && bytes[o+2]>120}.count
        }
        if !standalone {precondition(brightText>500,"context text must remain visible beside preview")}
        let colored=(0..<height).reduce(0) {count,y in
            count+(0..<(standalone ? width:310)).filter{x in let o=(y*width+x)*4;return bytes[o+1]>90 && (Int(bytes[o+1])-Int(bytes[o+2])>20 || Int(bytes[o+2])-Int(bytes[o])>40)}.count
        }
        if preview {precondition(colored>70,"active fingers must render with visible color")}
        else {precondition(colored==0,"tracking and room warnings must not display a gesture")}
        if !standalone && !cue.hudLines.isEmpty {
            let instructionPixels=(180..<min(height,320)).reduce(0) {count,y in
                count+(textStart..<width).filter{x in let o=(y*width+x)*4;return bytes[o]>100 && bytes[o+1]>100 && bytes[o+2]>100}.count
            }
            precondition(instructionPixels>200,"contextual instructions must remain below the headline")
        }
        if stereo {
            precondition(image[0] != image[1],"both eye matrices must be used")
            // Each amplified layer must exactly match a separate mono draw of
            // that eye. A difference between layers alone would miss swapped
            // projections or wrongly indexed instance/vertex data.
            let mono=try KleptonMovementHUDRenderer(device:device,color:.bgra8Unorm,amplification:1)
            let monoDirect=try KleptonGesturePreviewRenderer(device:device,color:.bgra8Unorm,amplification:1)
            let md=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:width,height:height,mipmapped:false)
            md.usage = .renderTarget;md.storageMode = .shared
            let mt=device.makeTexture(descriptor:md)!
            md.pixelFormat = .depth32Float;md.storageMode = .private
            let mz=device.makeTexture(descriptor:md)!
            for eye in 0..<2 {
                for at in [Double(0),time] {
                    let pass=MTLRenderPassDescriptor();pass.colorAttachments[0].texture=mt
                    pass.colorAttachments[0].loadAction = .clear;pass.colorAttachments[0].storeAction = .store
                    pass.colorAttachments[0].clearColor=MTLClearColor(red:0.015,green:0.02,blue:0.027,alpha:1)
                    pass.depthAttachment.texture=mz;pass.depthAttachment.loadAction = .clear;pass.depthAttachment.clearDepth=0
                    let cmd=queue.makeCommandBuffer()!,enc=cmd.makeRenderCommandEncoder(descriptor:pass)!
                    enc.setViewport(.init(originX:0,originY:0,width:Double(width),height:Double(height),znear:0,zfar:1))
                    if standalone {
                        var panel=matrix_identity_float4x4;panel[3]=SIMD4(0.429,-0.24,-1.4,1)
                        monoDirect.draw(enc,kind:.teleportCancel,hand:hand,time:at,worldFromPanel:panel,viewProjection:[views[eye]])
                    } else {
                        let frame=exampleFrame(at)
                        precondition(mono.draw(enc,frame:frame,rawDevice:matrix_identity_float4x4,viewProjection:[views[eye]],context:UInt64(eye+2)))
                    }
                    enc.endEncoding();cmd.commit();cmd.waitUntilCompleted();precondition(cmd.status == .completed)
                }
                var monoBytes=[UInt8](repeating:0,count:width*height*4)
                mt.getBytes(&monoBytes,bytesPerRow:width*4,from:MTLRegionMake2D(0,0,width,height),mipmapLevel:0)
                precondition(monoBytes==image[eye],"amplified eye must exactly match reversed-Z mono reference")
            }
        }
        if args.count>1 {
            writePNG(bytes,path:args[1])
            if stereo {writePNG(image[1],path:args[1].replacingOccurrences(of:".png",with:"-right.png"))}
        }
        if preview && !standalone {
            let sameStage=render(time)[0];precondition(sameStage==bytes,"identical animation times must rasterize deterministically")
            // The loop intentionally rests at ready. One arbitrary time step
            // can land in that same plateau across the wrap, so inspect a
            // complete set of quarter-cycle offsets instead.
            var changed=false
            for fraction in [0.25,0.5,0.75] {
                if render(time+KleptonGesturePreview.duration*fraction)[0] != bytes {changed=true}
            }
            precondition(changed,"expected gesture must visibly animate over its cycle")
            let afterQuiet=render(time+KleptonGesturePreview.duration,quiet:true)[0]
            precondition(afterQuiet==quiet,"quiet cue must remove both example and text")
        }
        if args.contains("--frames"),args.count>1 {
            let folder=URL(fileURLWithPath:args[1]).deletingPathExtension().path+"-frames"
            try FileManager.default.createDirectory(atPath:folder,withIntermediateDirectories:true)
            for index in 0..<53 {
                let pixels=render(Double(index)/24)[0]
                writePNG(pixels,path:folder+String(format:"/%03d.png",index))
            }
            print("Native renderer animation frames: \(folder) (53 frames at24fps)")
        }
        print("Movement HUD: \(requested), time=\(time), hand=\(hand), eyes=\(eyes), textPixels=\(brightText), activeFingerPixels=\(colored). Host raster only; physical readability remains unverified.")
    }
}
