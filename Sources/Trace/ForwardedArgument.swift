/// An argument a stamped forwarder carries into the isolation it forwards to, unchecked.
///
/// The forwarder hands a conformer the caller's own argument values, exactly as an un-forwarded call
/// would, so the compiler's sending check is answered once here instead of on every conformer. A box
/// rather than a `nonisolated(unsafe)` constant, because Swift warns that the attribute is
/// unnecessary on every argument whose type is already `Sendable`, and that warning has no
/// diagnostic group an adopter could downgrade.
public struct ForwardedArgument<Value>: @unchecked Sendable {
    /// The argument as the caller passed it.
    public let value: Value

    /// Wraps the argument a forwarded call was made with.
    ///
    /// - Parameter value: The caller's argument, handed on unchanged.
    public init(_ value: Value) {
        self.value = value
    }
}
