import Foundation

enum KleptonPewTraceConfiguration {
    enum ConfigurationError:Error {case disabled,unavailable}

    // Metadata is generated from the actual build inputs, never copied from
    // the trace being replayed. Capture begins only for the enabled recognizer.
    static func identity(pewEnabled:Bool,info:[String:Any]?=nil)throws->KleptonPewTrace.Identity {
        guard pewEnabled else {throw ConfigurationError.disabled}
        let values=info ?? Bundle.main.infoDictionary ?? [:]
        func digest(_ key:String)throws->String {
            guard let value=values[key] as? String,value.utf8.count==64,
                  value.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}) else {
                throw ConfigurationError.unavailable
            }
            return value
        }
        guard let build=values["CFBundleVersion"] as? String,!build.isEmpty else {
            throw ConfigurationError.unavailable
        }
        let identity=KleptonPewTrace.Identity(sourceSHA256:try digest("KleptonPewTraceSourceSHA256"),
                     settingsSHA256:try digest("KleptonPewTraceEnabledSettingsSHA256"),
                     build:build,platform:ProcessInfo.processInfo.operatingSystemVersionString,
                     compiler:values["KleptonPewTraceCompiler"] as? String ?? "unspecified")
        guard identity.valid else {throw ConfigurationError.unavailable}
        return identity
    }
}
