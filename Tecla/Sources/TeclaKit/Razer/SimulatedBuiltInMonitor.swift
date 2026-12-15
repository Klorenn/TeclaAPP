public final class SimulatedBuiltInMonitor: Sendable {
    private let blade: SimulatedBlade
    private let model: BladeModel

    public init(blade: SimulatedBlade, model: BladeModel) {
        self.blade = blade
        self.model = model
    }

    public func events() -> AsyncStream<BuiltInKeyboardEvent> {
        AsyncStream { $0.yield(.found(model, blade)) }
    }
}
