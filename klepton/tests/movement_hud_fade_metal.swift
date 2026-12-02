import Foundation
import Metal
import simd

@main enum MovementHUDFadeMetalTests {
    static func main() throws {
        let device=MTLCreateSystemDefaultDevice()!,queue=device.makeCommandQueue()!
        let renderer=try KleptonMovementHUDRenderer(device:device,color:.bgra8Unorm,amplification:1)
        let width=1280,height=384
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:width,height:height,mipmapped:false)
        d.usage = .renderTarget;d.storageMode = .shared
        let color=device.makeTexture(descriptor:d)!
        d.pixelFormat = .depth32Float;d.storageMode = .private
        let depth=device.makeTexture(descriptor:d)!
        let projection=simd_float4x4(SIMD4(1.65,0,0,0),SIMD4(0,5.9,0,0),SIMD4(0,0,0.1,0),SIMD4(0,1.416,0.65,1))
        func render(_ frame:KleptonMovementFrame)->(Bool,[UInt8]) {
            let pass=MTLRenderPassDescriptor();pass.colorAttachments[0].texture=color
            pass.colorAttachments[0].loadAction = .clear;pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor=MTLClearColor(red:0.1,green:0.1,blue:0.1,alpha:1)
            pass.depthAttachment.texture=depth;pass.depthAttachment.loadAction = .clear;pass.depthAttachment.clearDepth=0
            let cmd=queue.makeCommandBuffer()!,enc=cmd.makeRenderCommandEncoder(descriptor:pass)!
            enc.setViewport(.init(originX:0,originY:0,width:Double(width),height:Double(height),znear:0,zfar:1))
            let drawn=renderer.draw(enc,frame:frame,rawDevice:matrix_identity_float4x4,viewProjection:[projection],context:1)
            enc.endEncoding();cmd.commit();cmd.waitUntilCompleted();precondition(cmd.status == .completed)
            var bytes=[UInt8](repeating:0,count:width*height*4)
            color.getBytes(&bytes,bytesPerRow:width*4,from:MTLRegionMake2D(0,0,width,height),mipmapLevel:0)
            return (drawn,bytes)
        }
        func help(_ time:Double)->KleptonMovementFrame {
            var frame=KleptonMovementFrame(cue:.quiet,time:time)
            frame.hudHelp = .init(cue:.teleportRetryHelp,beganAt:0)
            return frame
        }
        let clear=render(.init(cue:.quiet,time:0))
        let full=render(help(1.9)),half=render(help(2.45)),gone=render(help(2.8))
        precondition(full.0 && half.0 && !gone.0,"help must render before expiry and disappear exactly at expiry")
        precondition(gone.1==clear.1,"expired help must leave no hand, text or backplate")
        func energy(_ bytes:[UInt8],_ xs:Range<Int>)->Int {
            var sum=0
            for y in 0..<height {for x in xs {for c in 0..<3 {
                let o=(y*width+x)*4+c;sum += abs(Int(bytes[o])-Int(clear.1[o]))
            }}}
            return sum
        }
        let handFull=energy(full.1,80..<300),handHalf=energy(half.1,80..<300)
        let textFull=energy(full.1,330..<1200),textHalf=energy(half.1,330..<1200)
        precondition(handFull>1000 && textFull>1000)
        precondition(handHalf>handFull/4 && handHalf<handFull*3/4,"hand and contact highlights must visibly fade")
        precondition(textHalf>textFull/4 && textHalf<textFull*3/4,"instruction and backplate must visibly fade")
        var warning=help(2.8);warning.cue = .positionLost
        let interrupted=render(warning),cleanWarning=render(.init(cue:.positionLost,time:2.8))
        precondition(interrupted.0 && interrupted.1==cleanWarning.1,"safety warning must stay fully visible regardless of expired help")
        for cue in [KleptonMovementCue.ready,.aim,.magazineSeated,.roundChambered,.showHands,.showFingers] {
            let normal=render(.init(cue:cue,time:3))
            precondition(!normal.0 && normal.1==clear.1,"normal play must remain free of automatic popup geometry")
        }
        print("Native Metal fade passed: hand energy \(handFull)→\(handHalf), text/backplate \(textFull)→\(textHalf); expired equals clear, safety unaffected, six ordinary cues suppressed. Host raster only.")
    }
}
