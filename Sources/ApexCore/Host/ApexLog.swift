/// Where the driver writes its log. The app gives its own; the tests give one that keeps the lines.
public protocol ApexLog: AnyObject {

    func debug(_ message: String)
    func info(_ message: String)
    func warn(_ message: String)
    func error(_ message: String)
    func trace(_ message: String)
    func deep(_ message: String)
}

public extension ApexLog {

    func trace(_ message: String) { info(message) }
    func deep(_ message: String) { trace(message) }
}

/// A log that drops every line.
public final class NoLog: ApexLog {

    public init() {}

    public func debug(_ message: String) {}
    public func info(_ message: String) {}
    public func warn(_ message: String) {}
    public func error(_ message: String) {}
}
