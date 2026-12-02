import Foundation
import CoreFoundation

// Compare a fixed native readout with signed, build-generated metadata. Archive
// bytes are verified by the Mac builder; the headset cannot hash a static
// archive that has already been linked into its executable.
enum KleptonFireTraceBuildConfiguration {
    struct Compiled:Sendable {
        let schema,bytes,available,sourceCount:UInt32
        let sourceSHA256,provenanceSHA256,buildSHA256:String?
    }
    static func identity(compiled:Compiled,info:[String:Any])->KleptonFireTraceCollector.NativeIdentity? {
        func digest(_ value:Any?)->String? {
            guard let s=value as? String,s.utf8.count==64,s.utf8.contains(where:{$0 != 48}),
                  s.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}) else{return nil}
            return s
        }
        guard compiled.schema==1,compiled.bytes==212,compiled.available==1,compiled.sourceCount>0,
              let source=digest(compiled.sourceSHA256),let provenance=digest(compiled.provenanceSHA256),
              let build=digest(compiled.buildSHA256),
              digest(info["KleptonFireNativeSourceSHA256"])==source,
              digest(info["KleptonFireNativeProvenanceSHA256"])==provenance,
              digest(info["KleptonFireNativeBuildSHA256"])==build,
              let count=info["KleptonFireNativeSourceCount"] as? NSNumber,
              CFGetTypeID(count) != CFBooleanGetTypeID(),
              count.decimalValue==Decimal(compiled.sourceCount),
              let kit=digest(info["KleptonFireNativeKitSHA256"]) else{return nil}
        var identity=KleptonFireTraceCollector.NativeIdentity(encoderSchema:"klepton_fire_native_explicit_v1")
        identity.nativeSourceSHA256=source;identity.nativeKitSHA256=kit
        identity.nativeBuildSHA256=build;identity.nativeProvenanceSHA256=provenance
        return identity
    }
}
