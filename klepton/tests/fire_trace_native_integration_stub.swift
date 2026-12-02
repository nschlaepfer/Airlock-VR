import Foundation
// Shared factory is not exercised by isolated instance-Capture interop tests.
// This shim is never included in an application target.
final class KleptonFireTraceIntegration:@unchecked Sendable {
    static let shared=KleptonFireTraceIntegration()
    func receive(_ event:KleptonPewTraceCapture.LifecycleEvent) {}
}
