import Observation
import Synchronization

/// Settings › Privacy "Hide balances" (ADR-285): while it is on, `VisionFormat` draws every money
/// amount as `mask`. One switch for the process, like `NetworkAccess`, because the formatters are
/// static. Reading it is observed, so a view that draws an amount redraws when the switch changes.
/// Edit fields, exports and stored data never go through the money formatters, so they keep the
/// real amounts.
public enum BalancePrivacy: Sendable {
    public static let mask = "••••"

    private final class Switch: Observable, Sendable {
        private let registrar = ObservationRegistrar()
        private let hidden = Mutex(false)

        var isHidden: Bool {
            registrar.access(self, keyPath: \.isHidden)
            return hidden.withLock { $0 }
        }

        func set(_ value: Bool) {
            guard hidden.withLock({ $0 }) != value else { return }
            registrar.withMutation(of: self, keyPath: \.isHidden) { hidden.withLock { $0 = value } }
        }
    }

    private static let shared = Switch()

    /// Replaces the process switch inside one task: tests, and figures that are not the user's
    /// money (exchange rates, the calculator, a format example).
    @TaskLocal public static var override: Bool?

    public static var isHidden: Bool { override ?? shared.isHidden }

    /// A task with its own `override` leaves the process switch alone.
    public static func setHidden(_ value: Bool) {
        guard override == nil else { return }
        shared.set(value)
    }

    /// `text`, or the mask while balances are hidden: for amounts drawn without a currency.
    public static func amount(_ text: @autoclosure () -> String) -> String { isHidden ? mask : text() }

    /// Text that stays readable while balances are hidden.
    public static func revealed<Value>(_ body: () throws -> Value) rethrows -> Value {
        try $override.withValue(false, operation: body)
    }
}
