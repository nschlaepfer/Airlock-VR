import Foundation
import Metal
import simd
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

@main enum RoomObstacleMetalTests {
    static func main() throws {
        guard let device=MTLCreateSystemDefaultDevice(),let queue=device.makeCommandQueue() else{fatalError("Metal unavailable")}
        let renderer=try KleptonRoomObstacleRenderer(device:device,color:.bgra8Unorm,amplification:1)
        let floors=[KleptonRoomTriangle(SIMD3(-2,0,-2),SIMD3(2,0,-2),SIMD3(2,0,2))!,KleptonRoomTriangle(SIMD3(-2,0,-2),SIMD3(2,0,2),SIMD3(-2,0,2))!]
        let wall=[KleptonRoomTriangle(SIMD3(-2,0,-1),SIMD3(2,0,-1),SIMD3(2,3,-1))!,KleptonRoomTriangle(SIMD3(-2,0,-1),SIMD3(2,3,-1),SIMD3(-2,3,-1))!]
        let map=KleptonRoomMeshMap(floors:floors,obstacles:wall,head:SIMD3(0,1.6,-0.6))!
        var centroids=[Double]()
        for (index,shift) in [Float(-0.06),Float(0.06)].enumerated() {
            let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:256,height:256,mipmapped:false)
            desc.usage = .renderTarget;desc.storageMode = .shared
            let texture=device.makeTexture(descriptor:desc)!
            desc.pixelFormat = .depth32Float;desc.storageMode = .private
            let depth=device.makeTexture(descriptor:desc)!
            let pass=MTLRenderPassDescriptor();pass.colorAttachments[0].texture=texture
            pass.colorAttachments[0].loadAction = .clear;pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0)
            pass.depthAttachment.texture=depth;pass.depthAttachment.loadAction = .clear
            let command=queue.makeCommandBuffer()!,encoder=command.makeRenderCommandEncoder(descriptor:pass)!
            encoder.setViewport(.init(originX:0,originY:0,width:256,height:256,znear:0,zfar:1))
            let projection=simd_float4x4(SIMD4(1,0,0,0),SIMD4(0,1,0,0),SIMD4(0,0,0,0),SIMD4(shift,-1.6,0.5,1))
            precondition(!renderer.draw(encoder,map:map,head:SIMD3(0,1.6,0),hands:[],rawDevice:matrix_identity_float4x4,viewProjection:[projection]),"clear space remains visually quiet")
            precondition(renderer.draw(encoder,map:map,head:SIMD3(0,1.6,-0.6),hands:[SIMD3(0.7,1.3,-0.95)],rawDevice:matrix_identity_float4x4,viewProjection:[projection]),"nearby wall/hand should encode local markers")
            encoder.endEncoding();command.commit();command.waitUntilCompleted()
            precondition(command.status == .completed,"Metal draw failed")
            var bytes=[UInt8](repeating:0,count:256*256*4)
            texture.getBytes(&bytes,bytesPerRow:256*4,from:MTLRegionMake2D(0,0,256,256),mipmapLevel:0)
            var total=0,xsum=0,maxAlpha:UInt8=0
            for y in 0..<256 {for x in 0..<256 {
                let i=(y*256+x)*4,a=bytes[i+3];maxAlpha=max(maxAlpha,a)
                precondition(bytes[i]<=a && bytes[i+1]<=a && bytes[i+2]<=a,"RGB must stay premultiplied")
                if a>3 {total+=1;xsum+=x}
            }}
            FileHandle.standardError.write(Data("marker pixels=\(total) peak alpha=\(maxAlpha)\n".utf8))
            precondition(total>50 && total<600,"markers must stay sparse rather than form an opaque cage")
            precondition(maxAlpha>20 && maxAlpha<=72,"markers should be visible but softly capped")
            centroids.append(Double(xsum)/Double(total))
            if index==0,CommandLine.arguments.count>1 {
                let data=Data(bytes),provider=CGDataProvider(data:data as CFData)!
                let image=CGImage(width:256,height:256,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:1024,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little),provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
                let destination=CGImageDestinationCreateWithURL(URL(fileURLWithPath:CommandLine.arguments[1]) as CFURL,UTType.png.identifier as CFString,1,nil)!
                CGImageDestinationAddImage(destination,image,nil);precondition(CGImageDestinationFinalize(destination))
            }
        }
        precondition(centroids[1]-centroids[0]>12,"separate eye projections must move the rendered markers")
        print("Room markers: sparse, softly capped, premultiplied and separate projections passed on Mac Metal. Headset appearance unverified.")
    }
}
