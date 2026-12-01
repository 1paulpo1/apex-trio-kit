import Foundation

/// A value that is safe to read and set from any queue: each read and each write is whole.
/// Reports arrive on the Bluetooth queue and are read on others.
@propertyWrapper
public final class Atomic<Value> {

    private var value: Value
    private let lock = NSLock()

    public init(wrappedValue: Value) {
        value = wrappedValue
    }

    public var wrappedValue: Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
        set {
            lock.lock()
            value = newValue
            lock.unlock()
        }
    }
}

extension Atomic where Value: ExpressibleByNilLiteral {

    /// A value that may be nothing starts as nothing.
    public convenience init() {
        self.init(wrappedValue: nil)
    }
}
