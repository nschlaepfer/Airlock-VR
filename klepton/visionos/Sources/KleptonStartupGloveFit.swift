import Foundation
import simd

// Session-local joint fitting only. No camera, room mesh, LiDAR samples or
// joint recordings. Thickness/surface shape remain the authored mesh estimate.
struct KleptonStartupGloveFit {
    struct Measurement:Equatable {
        let boneLengths:[Float]
        let palmScale:Float
    }
    struct Output {
        let points:[SIMD3<Float>]
        let palmScale:Float
        let hasMeasuredJointFit:Bool
        let surfaceShapeIsEstimated=true
    }
    private struct Sample {let value:Float;let time:Double}
    private let parents:[Int],nominalLengths:[Float],nominalPalm:Float,index:Int,little:Int
    private var windows:[[Sample]]
    private var palmWindow=[Sample]()
    private var lastObservation:Double?
    private var fittedAt:Double?
    private(set) var measurement:Measurement?
    // Collect bounded distinct observations across at least350ms. Sampling
    // no faster than50Hz keeps the time span attainable at high tracker rates.
    private static let count=24,capacity=32,minimumSpan=0.35,spacing=0.02,transition=0.25

    init(rig:KleptonStartupGloveRig) {
        parents=rig.parentIndices
        let p=rig.canonicalPoints
        nominalLengths=p.indices.map {i in i==0 ? 0:simd_distance(p[i],p[rig.parentIndices[i]])}
        index=rig.semanticNames.firstIndex(of:"indexFingerKnuckle")!
        little=rig.semanticNames.firstIndex(of:"littleFingerKnuckle")!
        nominalPalm=simd_distance(p[index],p[little])
        windows = .init(repeating:[],count:p.count)
    }
    var evidenceCounts:[Int] {windows.map(\.count)}

    mutating func resetSession() {
        measurement=nil;fittedAt=nil;lastObservation=nil
        clearEvidence()
    }
    mutating func trackingLost() {
        // A brief occlusion/recenter does not change bone lengths. Unfinished
        // evidence is discarded; retain the last timestamp to reject reuse.
        clearEvidence()
    }
    private mutating func clearEvidence() {
        for i in windows.indices {windows[i].removeAll(keepingCapacity:true)}
        palmWindow.removeAll(keepingCapacity:true)
    }
    mutating func update(points:[SIMD3<Float>],directlyTracked:[Bool],anchorTracked:Bool,
                         observedAt:Double,now:Double)->Output? {
        guard anchorTracked,points.count==parents.count,directlyTracked.count==parents.count,
              observedAt.isFinite,now.isFinite,now-observedAt >= -0.02,now-observedAt<=0.1,
              points.allSatisfy({$0.x.isFinite && $0.y.isFinite && $0.z.isFinite}),
              points.allSatisfy({simd_distance($0,points[0])<0.4}) else {
            trackingLost();return nil
        }
        let fresh=lastObservation.map{observedAt>$0} ?? true
        if let last=lastObservation,observedAt<last {return nil}
        if fresh {
            lastObservation=observedAt
            if measurement==nil {
                for i in 1..<points.count where directlyTracked[i] && directlyTracked[parents[i]] {
                    let length=simd_distance(points[i],points[parents[i]])
                    if plausible(length,nominal:nominalLengths[i]) {
                        Self.append(length,at:observedAt,to:&windows[i])
                    }
                }
                if directlyTracked[0] && directlyTracked[index] && directlyTracked[little] {
                    let span=simd_distance(points[index],points[little])
                    if plausible(span,nominal:nominalPalm) {Self.append(span,at:observedAt,to:&palmWindow)}
                }
                let lengths=windows.dropFirst().map(Self.robust)
                if let palm=Self.robust(palmWindow),lengths.allSatisfy({$0 != nil}) {
                    measurement = .init(boneLengths:[0]+lengths.map{$0!},palmScale:palm/nominalPalm)
                    fittedAt=now
                    clearEvidence()
                }
            }
        }
        guard let measurement,let fittedAt else {
            return Output(points:points,palmScale:1,hasMeasuredJointFit:false)
        }
        let t=Float(max(0,min(1,(now-fittedAt)/Self.transition)))
        let blend=t*t*(3-2*t)
        var fitted=points
        for i in 1..<points.count {
            let delta=points[i]-points[parents[i]],length=simd_length(delta)
            guard length.isFinite,length>0.00001 else{return nil}
            // Directions are from this observation, with no temporal lag or
            // intent prediction. Only the one-time size transition is eased.
            let target=length+(measurement.boneLengths[i]-length)*blend
            fitted[i]=fitted[parents[i]]+delta/length*target
        }
        return Output(points:fitted,palmScale:1+(measurement.palmScale-1)*blend,hasMeasuredJointFit:true)
    }
    private func plausible(_ value:Float,nominal:Float)->Bool {
        value.isFinite && nominal>0.00001 && value>nominal*0.4 && value<nominal*2.5
    }
    private static func append(_ value:Float,at time:Double,to window:inout [Sample]) {
        guard window.last.map({time-$0.time>=spacing}) ?? true else{return}
        if window.count==capacity {window.removeFirst()}
        window.append(Sample(value:value,time:time))
    }
    private static func median(_ values:[Float])->Float {
        let sorted=values.sorted(),middle=sorted.count/2
        return sorted.count.isMultiple(of:2) ? (sorted[middle-1]+sorted[middle])*0.5:sorted[middle]
    }
    private static func robust(_ window:[Sample])->Float? {
        guard window.count>=count,let first=window.first,let last=window.last,last.time-first.time>=minimumSpan else{return nil}
        let center=median(window.map(\.value))
        let mad=median(window.map{abs($0.value-center)})
        // MAD alone can be zero for a barely-majority cluster. Require a
        // stable supermajority too, so a bimodal scale stream cannot freeze.
        let inliers=window.filter{abs($0.value-center)<=center*0.05}.count
        guard center>0,mad/center<=0.05,inliers*5>=window.count*4 else{return nil}
        return center
    }
}
