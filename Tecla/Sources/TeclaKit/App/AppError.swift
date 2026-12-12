/// Errors the app raises itself (not the session or the transport).
public enum AppError: Error, Equatable, Sendable {
    /// The keyboard has not answered the identity request yet.
    case notIdentified
    /// The model is not in the catalog: only identification is allowed, so no backup.
    case unknownModel
}
