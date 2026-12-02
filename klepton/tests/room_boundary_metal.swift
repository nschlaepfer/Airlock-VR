import Foundation
import Metal
import simd
@main enum BoundaryMetalTest {
    static func main() throws {
        guard let device=MTLCreateSystemDefaultDevice(),let queue=device.makeCommandQueue() else{fatalError("Metal unavailable")}
        let renderer=try KleptonRoomBoundaryRenderer(device:device,color:.bgra8Unorm,amplification:1)
        let area=KleptonRoomArea(worldFromArea:matrix_identity_float4x4)!
        var centroids=[Double]()
        var time=1.0
        for shift:Float in [-0.08,0.08] {
            let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:128,height:128,mipmapped:false)
            desc.usage = .renderTarget;desc.storageMode = .shared
            let tex=device.makeTexture(descriptor:desc)!
            desc.pixelFormat = .depth32Float;desc.storageMode = .private
            let depth=device.makeTexture(descriptor:desc)!
            let pass=MTLRenderPassDescriptor();pass.colorAttachments[0].texture=tex
            pass.colorAttachments[0].loadAction = .clear;pass.colorAttachments[0].storeAction = .store
            pass.depthAttachment.texture=depth;pass.depthAttachment.loadAction = .clear
            let cmd=queue.makeCommandBuffer()!,enc=cmd.makeRenderCommandEncoder(descriptor:pass)!
            enc.setViewport(.init(originX:0,originY:0,width:128,height:128,znear:0,zfar:1))
            let projection=simd_float4x4(SIMD4(1,0,0,0),SIMD4(0,0,0,0),SIMD4(0,1,0,0),SIMD4(shift,0,0.5,1))
            precondition(!renderer.draw(enc,area:area,head:SIMD3(0,1.6,0),viewProjection:[projection],at:time),"new scene should stay quiet at centre")
            precondition(renderer.draw(enc,area:area,head:SIMD3(0.72,1.6,0),viewProjection:[projection],at:time+0.02),"near-edge cue should encode")
            enc.endEncoding();cmd.commit();cmd.waitUntilCompleted();precondition(cmd.status == .completed)
            var bytes=[UInt8](repeating:0,count:128*128*4)
            tex.getBytes(&bytes,bytesPerRow:128*4,from:MTLRegionMake2D(0,0,128,128),mipmapLevel:0)
            var total=0,xsum=0
            for y in 0..<128 {for x in 0..<128 where bytes[(y*128+x)*4+2]>20 {total+=1;xsum+=x}}
            precondition(total>60 && total<400,"one boundary edge should be visible, not the entire square")
            precondition(Double(xsum)/Double(total)>90,"only the nearby right edge should be lit")
            centroids.append(Double(xsum)/Double(total))
            time+=1
        }
        precondition(centroids[1]-centroids[0]>7,"per-eye projection shift was ignored")
        for opacity:Float in [1,0.5,0,.nan] {
            let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:16,height:16,mipmapped:false)
            desc.usage = .renderTarget;desc.storageMode = .shared
            let tex=device.makeTexture(descriptor:desc)!
            desc.pixelFormat = .depth32Float;desc.storageMode = .private
            let depth=device.makeTexture(descriptor:desc)!
            let pass=MTLRenderPassDescriptor();pass.colorAttachments[0].texture=tex
            pass.colorAttachments[0].loadAction = .clear;pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor=MTLClearColorMake(1,1,1,1)
            pass.depthAttachment.texture=depth;pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.clearDepth=0.7
            let cmd=queue.makeCommandBuffer()!,enc=cmd.makeRenderCommandEncoder(descriptor:pass)!
            enc.setViewport(.init(originX:0,originY:0,width:16,height:16,znear:0,zfar:1))
            renderer.fadeGame(enc,opacity:opacity)
            enc.endEncoding();cmd.commit();cmd.waitUntilCompleted();precondition(cmd.status == .completed)
            var bytes=[UInt8](repeating:0,count:16*16*4)
            tex.getBytes(&bytes,bytesPerRow:16*4,from:MTLRegionMake2D(0,0,16,16),mipmapLevel:0)
            let expected=Int((opacity.isFinite ? opacity:0)*255)
            precondition(bytes.allSatisfy{abs(Int($0)-expected)<=1},"RGB and alpha must fade equally, including complete passthrough")
        }
        print("Boundary grid rendered two projections; premultiplied passthrough fade passed at 1/half/zero/invalid on Mac. Headset stereo/comfort unverified.")
    }
}
