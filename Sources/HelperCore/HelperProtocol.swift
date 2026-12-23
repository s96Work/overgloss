#if canImport(ObjectiveC)
import Foundation

/// The helper's side of the XPC connection. Requests and answers are JSON (`Messages.swift`);
/// a model arrives as an open file, so the helper never needs the right to open one.
@objc public protocol HelperProtocol {
    /// Answers with `HelperReply<HelperHealth>`, also while a model is writing.
    func health(reply: @escaping @Sendable (Data) -> Void)
    /// `spec` is a `ModelSpec`. Answers with `HelperReply<LoadReport>`.
    func loadModel(_ file: FileHandle, spec: Data, reply: @escaping @Sendable (Data) -> Void)
    /// `request` is a `GenerateRequest`. Text on the way comes through `HelperClientProtocol`,
    /// the end as `HelperReply<GenerateResult>`.
    func generate(_ ticket: UUID, request: Data, reply: @escaping @Sendable (Data) -> Void)
    func cancel(_ ticket: UUID)
    func unload(reply: @escaping @Sendable () -> Void)
    /// Ends the process at once. For a helper that hangs.
    func quit()
}

/// The app's side.
@objc public protocol HelperClientProtocol {
    /// Everything written so far for this ticket.
    func wrote(_ text: String, ticket: UUID)
}

public enum HelperName {
    /// The bundle identifier of the XPC service inside the app.
    public static let service = "app.overgloss.mac.helper"
}
#endif
