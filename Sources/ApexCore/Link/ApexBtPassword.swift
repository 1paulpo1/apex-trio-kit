import Foundation

public enum ApexBtPasswordError: Error, Equatable {
    case notSixDigits
    case notSettable
}

/// The pump's Bluetooth password: presented on every link, and changed by a command. The pump shows it and never sends it.
public enum ApexBtPassword {

    /// How many digits the pump shows and expects.
    public static let digits = 6

    /// What a pump without a password expects.
    public static let none = "000000"

    /// The pump's answer to an accepted password.
    public static let accepted: UInt8 = 0x00

    /// What the change command adds to the password it carries.
    public static let changeOffset = 65_536

    /// The lowest password the driver sets: one above `none`, which is the pump's way of having none.
    public static let minSettable = 1

    /// The highest password the change command can carry.
    public static let maxSettable = 999_999 - changeOffset

    /// Whether `text` is a password the pump could be showing.
    public static func isValid(_ text: String) -> Bool {
        let trimmed = Array(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        return trimmed.count == digits && trimmed.allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
    }

    /// What is written to present `password`.
    ///
    /// - Throws: `ApexBtPasswordError.notSixDigits` if `password` is not six digits
    public static func authValue(_ password: String) throws -> [UInt8] {
        let trimmed = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValid(trimmed) else { throw ApexBtPasswordError.notSixDigits }
        return Array((trimmed + trimmed).utf8)
    }

    /// Whether the change command can set `value`.
    public static func isSettable(_ value: Int) -> Bool {
        (minSettable...maxSettable).contains(value)
    }

    /// A new password for the pump, picked at random from what the change command can set.
    public static func random() -> Int {
        Int.random(in: minSettable...maxSettable)
    }

    /// The payload of the change command for `value`: the six digits of `value` plus `changeOffset`.
    /// The pump may end up holding the payload read literally instead, see `candidatesFor`.
    ///
    /// - Throws: `ApexBtPasswordError.notSettable` if `value` is outside `minSettable`...`maxSettable`
    public static func changePayload(_ value: Int) throws -> [UInt8] {
        guard isSettable(value) else { throw ApexBtPasswordError.notSettable }
        return format(value + changeOffset).utf8.map { $0 - 0x30 }
    }

    /// The passwords the pump may hold after a change asked for `value`, likeliest first; presented in turn.
    public static func candidatesFor(_ value: Int) -> [String] {
        [format(value), format(value + changeOffset)]
    }

    /// `value` as the pump shows it.
    public static func format(_ value: Int) -> String {
        var text = String(value)
        while text.count < digits { text = "0" + text }
        return text
    }
}

/// The wait before the next attempt at a link. The link changes it under its own lock, together with
/// the link's end, so a connect that sees the link idle sees the wait too; it is read without one.
public final class ApexBackoff {

    private let now: () -> Int
    @Atomic private var failureCount = 0
    @Atomic private var blockedUntil = 0

    /// - Parameter now: the clock, milliseconds
    public init(now: @escaping () -> Int) {
        self.now = now
    }

    /// Attempts in a row that never gave a usable link: what sets the wait before the next.
    public var failures: Int { failureCount }

    /// How long connecting is held off, milliseconds, 0 when it is allowed.
    public var remainingMs: Int { max(blockedUntil - now(), 0) }

    /// Set the wait after a link ended.
    ///
    /// - Parameters:
    ///   - wasReady: the link had been usable: its end is no failure
    ///   - stackAnswered: the stack answered the attempt; false when it never did
    ///   - released: the driver let go of a link the stack had handed over
    /// - Returns: the wait set, milliseconds
    @discardableResult
    public func afterEnd(wasReady: Bool, stackAnswered: Bool, released: Bool) -> Int {
        // Only an attempt that never gave a usable link counts towards the wait.
        let failedWait: Int
        if wasReady {
            failedWait = 0
        } else if stackAnswered {
            // The stack answered: it works, and the pump is out of reach. A flat wait.
            failedWait = Self.answeredMs
        } else {
            // The stack said nothing: it is wedged, and only time helps, more of it each round.
            failedWait = min(Self.baseMs << min(failureCount, Self.maxShift), Self.capMs)
        }
        // A link the driver let go of may still be up on the radio: asked for again at once, the stack
        // hands that one back half set up, and the attempt hangs until its step times out.
        let wait = max(failedWait, released ? Self.releaseSettleMs : 0)
        failureCount = wasReady || stackAnswered ? 0 : failureCount + 1
        blockedUntil = wait == 0 ? 0 : now() + wait
        return wait
    }

    /// Hold connecting off after the stack refused to start an attempt at all: it would refuse again at once.
    @discardableResult
    public func afterRefusal() -> Int {
        blockedUntil = max(blockedUntil, now() + Self.answeredMs)
        return Self.answeredMs
    }

    /// The wait after the driver lets a link go, before it asks for a new one.
    public static let releaseSettleMs = 3_000
    /// The wait after an attempt the stack never answered; it doubles from here.
    private static let baseMs = 5_000
    /// The wait after an attempt the stack refused: flat, the stack works.
    public static let answeredMs = 15_000
    private static let capMs = 60_000
    /// Keeps the doubling from overflowing.
    private static let maxShift = 5
}
