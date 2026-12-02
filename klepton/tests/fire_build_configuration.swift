import Foundation

@main enum FireBuildConfigurationTests {
    static var checks=0
    static func check(_ value:Bool,_ why:String) {checks+=1;if !value {fatalError(why)}}
    static func main() {
        typealias Configuration=KleptonFireTraceBuildConfiguration
        let source=String(repeating:"a",count:64),provenance=String(repeating:"b",count:64)
        let build=String(repeating:"c",count:64),kit=String(repeating:"d",count:64)
        let compiled=Configuration.Compiled(schema:1,bytes:212,available:1,sourceCount:341,
            sourceSHA256:source,provenanceSHA256:provenance,buildSHA256:build)
        let info:[String:Any] = ["KleptonFireNativeSourceSHA256":source,"KleptonFireNativeProvenanceSHA256":provenance,
            "KleptonFireNativeBuildSHA256":build,"KleptonFireNativeKitSHA256":kit,"KleptonFireNativeSourceCount":341]
        let accepted=Configuration.identity(compiled:compiled,info:info)
        check(accepted?.nativeSourceSHA256==source && accepted?.nativeBuildSHA256==build,"matching compiled source/build accepted")
        check(accepted?.nativeProvenanceSHA256==provenance && accepted?.nativeKitSHA256==kit,"build provenance and linked archive kit retained separately")
        check(accepted?.encoderSchema=="klepton_fire_native_explicit_v1","known wire encoder recorded")
        for key in ["KleptonFireNativeSourceSHA256","KleptonFireNativeProvenanceSHA256","KleptonFireNativeBuildSHA256"] {
            for bad:Any in [String(repeating:"e",count:64),String(repeating:"A",count:64),String(repeating:"0",count:64),"",String(repeating:"a",count:65),7] {
                var changed=info;changed[key]=bad
                check(Configuration.identity(compiled:compiled,info:changed)==nil,"wrong/malformed signed metadata cannot qualify actual native component")
            }
            var absent=info;absent.removeValue(forKey:key)
            check(Configuration.identity(compiled:compiled,info:absent)==nil,"missing metadata has no guessed default")
        }
        for bad:Any in ["",String(repeating:"0",count:64),String(repeating:"Z",count:64),String(repeating:"d",count:63),7] {
            var changed=info;changed["KleptonFireNativeKitSHA256"]=bad
            check(Configuration.identity(compiled:compiled,info:changed)==nil,"missing/malformed actual kit claim refused")
        }
        for bad:Any in [340,342,0,-1,341.25,true,"341"] {
            var changed=info;changed["KleptonFireNativeSourceCount"]=bad
            check(Configuration.identity(compiled:compiled,info:changed)==nil,"source count must exactly match native readout and cannot be bool/string")
        }
        for variant in [Configuration.Compiled(schema:2,bytes:212,available:1,sourceCount:341,sourceSHA256:source,provenanceSHA256:provenance,buildSHA256:build),
                        .init(schema:1,bytes:208,available:1,sourceCount:341,sourceSHA256:source,provenanceSHA256:provenance,buildSHA256:build),
                        .init(schema:1,bytes:212,available:0,sourceCount:341,sourceSHA256:source,provenanceSHA256:provenance,buildSHA256:build),
                        .init(schema:1,bytes:212,available:1,sourceCount:0,sourceSHA256:source,provenanceSHA256:provenance,buildSHA256:build),
                        .init(schema:1,bytes:212,available:1,sourceCount:341,sourceSHA256:nil,provenanceSHA256:provenance,buildSHA256:build),
                        .init(schema:1,bytes:212,available:1,sourceCount:341,sourceSHA256:source,provenanceSHA256:nil,buildSHA256:build),
                        .init(schema:1,bytes:212,available:1,sourceCount:341,sourceSHA256:source,provenanceSHA256:provenance,buildSHA256:nil)] {
            check(Configuration.identity(compiled:variant,info:info)==nil,"invalid native readout refuses capture qualification")
        }
        // A well-formed archive digest is a signed builder claim, not a
        // runtime rehash of absent static archives. Test this scope explicitly.
        var otherKit=info;otherKit["KleptonFireNativeKitSHA256"]=String(repeating:"e",count:64)
        check(Configuration.identity(compiled:compiled,info:otherKit)?.nativeKitSHA256==String(repeating:"e",count:64),
              "archive content verification belongs to actual build/receipt gate")
        print("\(checks) native build metadata admission checks passed. No game/device/build authenticity claim beyond the tested comparison.")
    }
}
