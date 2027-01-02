import Foundation

/// Something read from the service: the last answer stays while a newer one cannot be had.
struct Loaded<Value: Sendable>: Sendable {
    var value: Value?
    /// By the service's clock.
    var at: Date = .now
    var trouble: Trouble?
}
