import Foundation

/// The helper, seen from the app. Everything it throws is a `HelperFailure`.
public protocol HelperConnection: Sendable {
    func health() async throws -> HelperHealth
    func load(_ file: FileHandle, _ spec: ModelSpec) async throws -> LoadReport
    /// Cancelling the task stops the model. `wrote` gets everything written so far.
    func generate(_ request: GenerateRequest, wrote: @escaping @Sendable (String) -> Void) async throws -> GenerateResult
    func unload() async
    /// For a helper that hangs. The next request starts a new one.
    func quit()
}
