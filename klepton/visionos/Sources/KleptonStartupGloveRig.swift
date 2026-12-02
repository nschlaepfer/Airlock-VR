import Foundation
import simd

enum KleptonStartupGloveHand:String,Codable,CaseIterable,Sendable {case left,right}

// The authored model supplies its actual bind matrices. ARKit's joint rotation
// axes are not assumed to be the Blender/USD bone bases.
struct KleptonStartupGloveRig {
    struct Definition:Decodable,Sendable {
        let asset:String
        let jointNames:[String]
        let semanticNames:[String]
        let parentIndices:[Int]
        let globalBindTransforms:[[Float]]
        let canonicalPositions:[[Float]]
        let directionChild:[Int]
        let leafDirectionParent:[Int]
        let modelTransform:[Float]
    }
    struct Document:Decodable,Sendable {
        let schema:Int
        let units:String
        let upAxis:String
        let hands:[String:Definition]
        func rig(_ hand:KleptonStartupGloveHand)throws->KleptonStartupGloveRig {
            guard schema==1,units=="meters",upAxis=="Y",let definition=hands[hand.rawValue] else {throw Error.invalidMetadata}
            return try .init(hand:hand,definition:definition)
        }
    }
    enum Error:Swift.Error {case invalidMetadata,invalidHierarchy,invalidBindTransform}
    struct Pose {
        let modelTransform:simd_float4x4
        let jointTransforms:[simd_float4x4]
    }
    let hand:KleptonStartupGloveHand
    let asset:String
    let jointNames:[String]
    let semanticNames:[String]
    let parentIndices:[Int]
    private let binds:[simd_float4x4]
    private let points:[SIMD3<Float>]
    private let references:[simd_float4x4]
    private let directionChild:[Int]
    private let leafDirectionParent:[Int]
    private let wrist:Int,index:Int,middle:Int,little:Int
    var canonicalPoints:[SIMD3<Float>] {points}

    static let semantics:[String] = ["wrist","thumbKnuckle","thumbIntermediateBase","thumbIntermediateTip","thumbTip"]
        + ["index","middle","ring","little"].flatMap {finger in
            ["Metacarpal","Knuckle","IntermediateBase","IntermediateTip","Tip"].map {finger+"Finger"+$0}
        }

    init(hand:KleptonStartupGloveHand,definition d:Definition)throws {
        let count=Self.semantics.count
        guard d.asset == (hand == .right ? "StartupGloveRight.usdz":"StartupGloveLeft.usdz"),
              d.jointNames.count==count,d.semanticNames.count==count,
              Set(d.jointNames).count==count,Set(d.semanticNames)==Set(Self.semantics),
              d.parentIndices.count==count,d.globalBindTransforms.count==count,
              d.canonicalPositions.count==count,d.directionChild.count==count,d.leafDirectionParent.count==count,
              d.jointNames.allSatisfy({!$0.isEmpty && $0.utf8.count<=512}),
              let model=Self.matrix(d.modelTransform),Self.close(model,matrix_identity_float4x4) else {throw Error.invalidMetadata}
        let wrist=d.semanticNames.firstIndex(of:"wrist")!
        let index=d.semanticNames.firstIndex(of:"indexFingerKnuckle")!
        let middle=d.semanticNames.firstIndex(of:"middleFingerKnuckle")!
        let little=d.semanticNames.firstIndex(of:"littleFingerKnuckle")!
        guard wrist==0,d.parentIndices[0] == -1,
              (1..<count).allSatisfy({d.parentIndices[$0]>=0 && d.parentIndices[$0]<$0}) else {throw Error.invalidHierarchy}
        let binds=try d.globalBindTransforms.map {values->simd_float4x4 in
            guard let m=Self.matrix(values),Self.rigid(m) else {throw Error.invalidBindTransform};return m
        }
        let points=try d.canonicalPositions.enumerated().map {i,p->SIMD3<Float> in
            guard p.count==3,p.allSatisfy(\.isFinite) else {throw Error.invalidMetadata}
            let v=SIMD3(p[0],p[1],p[2])
            guard simd_length(v)<1,simd_distance(v,Self.position(binds[i]))<0.0001 else {throw Error.invalidBindTransform}
            return v
        }
        guard let palm=Self.palm(points,wrist:wrist,index:index,middle:middle,little:little,hand:hand) else {throw Error.invalidMetadata}
        var references=[simd_float4x4]();references.reserveCapacity(count)
        for i in 0..<count {
            if i==wrist {references.append(palm);continue}
            let child=d.directionChild[i],parent=d.leafDirectionParent[i]
            let direction:SIMD3<Float>
            if child>=0 {
                guard child<count,d.parentIndices[child]==i else {throw Error.invalidHierarchy}
                direction=points[child]-points[i]
            } else {
                guard child == -1,parent==d.parentIndices[i] else {throw Error.invalidHierarchy}
                direction=points[i]-points[parent]
            }
            guard let frame=Self.frame(origin:points[i],direction:direction,normal:Self.vector(palm.columns.2)) else {throw Error.invalidMetadata}
            references.append(frame)
        }
        guard d.directionChild[wrist]==middle else {throw Error.invalidHierarchy}
        self.hand=hand;asset=d.asset;jointNames=d.jointNames;semanticNames=d.semanticNames
        parentIndices=d.parentIndices;self.binds=binds;self.points=points;self.references=references
        directionChild=d.directionChild;leafDirectionParent=d.leafDirectionParent
        self.wrist=wrist;self.index=index;self.middle=middle;self.little=little
    }

    // Input order is semanticNames, in the same tracking-space coordinates.
    // Only the pose is returned: this renderer has no controller/input channel.
    func pose(_ observed:[SIMD3<Float>],palmScale scale:Float=1)->Pose? {
        guard observed.count==points.count,observed.allSatisfy({$0.x.isFinite && $0.y.isFinite && $0.z.isFinite}),
              observed.allSatisfy({simd_distance($0,observed[wrist])<0.4}),
              let palm=Self.palm(observed,wrist:wrist,index:index,middle:middle,little:little,hand:hand) else {return nil}
        // Scale comes from the session's bounded fit, not noisy per-frame
        // palm measurements. Nominal scale is honest until a fit is available.
        guard scale.isFinite,scale>0.25,scale<4 else{return nil}
        let model=Self.scaled(palm,scale)*simd_inverse(references[wrist])
        var live=[simd_float4x4]();live.reserveCapacity(points.count)
        var targets=[simd_float4x4]();targets.reserveCapacity(points.count)
        var locals=[simd_float4x4]();locals.reserveCapacity(points.count)
        for i in points.indices {
            let reference:simd_float4x4
            if i==wrist {reference=palm}
            else {
                let parent=parentIndices[i]
                let inherited=simd_quatf(live[parent])*simd_quatf(references[parent]).inverse*simd_quatf(references[i])
                let direction=directionChild[i]>=0 ? observed[directionChild[i]]-observed[i]
                    : observed[i]-observed[leafDirectionParent[i]]
                guard let axis=Self.unit(direction) else{return nil}
                // Parallel transport parent roll, then align the longitudinal
                // direction. This remains defined when a finger bends parallel
                // to the palm normal; it does not assume an ARKit bone basis.
                let source=inherited.act(SIMD3<Float>(0,1,0))
                let dot=max(-1,min(1,simd_dot(source,axis)))
                let alignment=dot < -0.9999
                    ? simd_quatf(angle:.pi,axis:inherited.act(SIMD3<Float>(1,0,0)))
                    : simd_quatf(from:source,to:axis)
                reference=Self.transform(rotation:alignment*inherited,position:observed[i])
            }
            live.append(reference)
            let target=Self.scaled(reference,scale)*simd_inverse(references[i])*binds[i]
            targets.append(target)
            let local=(i==wrist ? simd_inverse(model):simd_inverse(targets[parentIndices[i]]))*target
            guard Self.finite(local) else{return nil}
            locals.append(local)
        }
        return Pose(modelTransform:model,jointTransforms:locals)
    }

    private static func unit(_ v:SIMD3<Float>)->SIMD3<Float>? {
        let length=simd_length(v);return length.isFinite && length>0.00001 ? v/length:nil
    }
    private static func palm(_ p:[SIMD3<Float>],wrist:Int,index:Int,middle:Int,little:Int,hand:KleptonStartupGloveHand)->simd_float4x4? {
        guard let inward=unit(simd_cross(p[index]-p[wrist],p[little]-p[wrist])*(hand == .right ? 1:-1)) else{return nil}
        return frame(origin:p[wrist],direction:p[middle]-p[wrist],normal:inward)
    }
    private static func frame(origin:SIMD3<Float>,direction:SIMD3<Float>,normal:SIMD3<Float>)->simd_float4x4? {
        guard let y=unit(direction),let x=unit(simd_cross(y,normal)),let z=unit(simd_cross(x,y)) else{return nil}
        return simd_float4x4(SIMD4(x,0),SIMD4(y,0),SIMD4(z,0),SIMD4(origin,1))
    }
    private static func transform(rotation:simd_quatf,position:SIMD3<Float>)->simd_float4x4 {
        var result=simd_float4x4(rotation);result.columns.3=SIMD4(position,1);return result
    }
    private static func scaled(_ m:simd_float4x4,_ scale:Float)->simd_float4x4 {
        simd_float4x4(m.columns.0*scale,m.columns.1*scale,m.columns.2*scale,m.columns.3)
    }
    static func vector(_ v:SIMD4<Float>)->SIMD3<Float> {SIMD3(v.x,v.y,v.z)}
    static func position(_ m:simd_float4x4)->SIMD3<Float> {vector(m.columns.3)}
    static func matrix(_ a:[Float])->simd_float4x4? {
        guard a.count==16,a.allSatisfy(\.isFinite) else{return nil}
        let m=simd_float4x4(SIMD4(a[0],a[1],a[2],a[3]),SIMD4(a[4],a[5],a[6],a[7]),
                          SIMD4(a[8],a[9],a[10],a[11]),SIMD4(a[12],a[13],a[14],a[15]))
        guard abs(m.columns.0.w)+abs(m.columns.1.w)+abs(m.columns.2.w)<0.0001,abs(m.columns.3.w-1)<0.0001 else{return nil}
        return m
    }
    static func finite(_ m:simd_float4x4)->Bool {(0..<4).allSatisfy {i in (0..<4).allSatisfy {m[i][$0].isFinite}}}
    static func close(_ a:simd_float4x4,_ b:simd_float4x4,tolerance:Float=0.0001)->Bool {
        (0..<4).allSatisfy {i in (0..<4).allSatisfy {abs(a[i][$0]-b[i][$0])<tolerance}}
    }
    private static func rigid(_ m:simd_float4x4)->Bool {
        let rotation=simd_float3x3(vector(m.columns.0),vector(m.columns.1),vector(m.columns.2))
        return abs(simd_determinant(rotation)-1)<0.001
            && (0..<3).allSatisfy {abs(simd_length(rotation[$0])-1)<0.001}
            && abs(simd_dot(rotation[0],rotation[1]))+abs(simd_dot(rotation[0],rotation[2]))+abs(simd_dot(rotation[1],rotation[2]))<0.001
    }
}
