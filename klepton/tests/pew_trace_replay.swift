// Offline, exact production Pew update/reset replay. Source/settings/build
// identity must be supplied from the current build provenance, never inferred
// from the trace being evaluated. No raw coordinates are printed.
import Foundation
@main enum PewTraceReplay {
    static func main()throws {
        guard CommandLine.arguments.count==5 else {
            FileHandle.standardError.write(Data("Usage: pew_trace_replay TRACE CURRENT_SOURCE_SHA256 CURRENT_SETTINGS_SHA256 CURRENT_BUILD\n".utf8))
            exit(2)
        }
        let identity=KleptonPewTrace.Identity(sourceSHA256:CommandLine.arguments[2],settingsSHA256:CommandLine.arguments[3],build:CommandLine.arguments[4])
        let result=KleptonPewTrace.replayFile(URL(fileURLWithPath:CommandLine.arguments[1]),expectedIdentity:identity)
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        FileHandle.standardOutput.write(try encoder.encode(result));FileHandle.standardOutput.write(Data([10]))
        if !result.parity {exit(2)}
    }
}
