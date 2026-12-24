import Foundation

/// The pump taken as not working.
///
/// The problem. A pump can stop answering while the link looks alive: the stack may lose a link
/// without reporting it, the pump may hang, or it may be out of range. Or it answers, but every
/// answer is broken (a bad CRC, a frame that does not decode), and may stay so. Requests sent then
/// bring nothing usable, and the driver would go on sending them without end: a bolus after a read
/// that brought nothing, a second and a third ask of every object, a heartbeat that waits on each
/// one. A command sent on such a link is a command whose fate nobody knows.
///
/// When it applies. Three requests in a row with no usable answer: no answer, or an answer that
/// cannot be read, over a link that was ready to carry the request; or three reads of one object that
/// brought nothing sound, see `ReadRule`. A request that could not be sent because there is no link is
/// a link problem, not a pump problem, and the exchange does not count it, see `ApexExchange`.
/// An answer the pump's heartbeat lay over is not counted: the heartbeat shows the pump is there.
///
/// The way out. The pump is taken as not working: the link is dropped first, then every request is
/// refused until the pump comes back, and what runs now ends as not done. The user is told once,
/// when the pump is taken as not working; the notice goes only when a heartbeat is reconciled in full,
/// see `onReconciled`. Not with the first usable answer: on a new link that is the answer to the
/// heartbeat period, and a pump with one object that keeps answering broken would make the notice come
/// and go at every link. The broken answers are in the log with their bytes, so that what happens can
/// be seen. The links do not come up by themselves, only a new connect brings one: the next heartbeat
/// watch, a command of the loop, a reconnection. The pump is back with its heartbeat frame, or with a new link.
public final class PumpDown {

    private let log: ApexLog
    private let trace: ApexTrace
    /// Drops the link, for the reason given.
    private let dropLink: (String) -> Void
    /// Tells the user: true when the pump is taken as not working, false at the first full reconciliation after it.
    private let tellUser: (Bool) -> Void

    private let lock = NSLock()
    private var isDown = false
    /// Requests in a row with no usable answer, see `noteReachability`.
    private var unreachable = 0
    /// The user was told the pump gives no usable answer, and no heartbeat was reconciled in full since.
    private var told = false

    public init(_ log: ApexLog, _ trace: ApexTrace, dropLink: @escaping (String) -> Void, tellUser: @escaping (Bool) -> Void = { _ in }) {
        self.log = log
        self.trace = trace
        self.dropLink = dropLink
        self.tellUser = tellUser
    }

    /// The pump is taken as not working: no request goes to it.
    public var down: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isDown
    }

    /// One request got a usable answer, `reached`, or not: no answer, or one that cannot be read; `why` is
    /// how it ended. After `unreachableBeforeDown` in a row with no usable answer the pump is taken as
    /// not working. Counted by request, so that the asks again of one read count too.
    ///
    /// - Returns: true when the pump was taken as not working now
    @discardableResult
    public func noteReachability(reached: Bool, why: String) -> Bool {
        lock.lock()
        if reached {
            unreachable = 0
            lock.unlock()
            return false
        }
        unreachable += 1
        let run = unreachable
        lock.unlock()
        if run < Self.unreachableBeforeDown { return false }
        log.error("Apex: \(run) requests in a row got no usable answer, the last one \(why)")
        trace.event(.ble, "link_dead", ["after": run, "why": why])
        notWorking("no usable answer to \(run) requests, the last one \(why)")
        return true
    }

    /// Three reads in a row brought nothing, `why`: the link is dropped, and nothing more is asked until the pump comes back.
    public func notWorking(_ why: String) {
        lock.lock()
        let wasDown = isDown
        let tell = !wasDown && !told
        if tell { told = true }
        lock.unlock()
        if !wasDown {
            log.error("Apex: the pump is taken as not working, \(why); nothing more is asked until its heartbeat or a new link")
            trace.event(.ble, "pump_down", ["why": why])
            if tell { tellUser(true) }
        }
        // The link first: a heartbeat still on its way over it must not bring the pump back.
        dropLink(why)
        lock.lock()
        isDown = true
        unreachable = 0
        lock.unlock()
    }

    /// A heartbeat was reconciled in full: the pump works, and the notice that it gave no usable answer goes.
    public func onReconciled() {
        lock.lock()
        let wasTold = told
        told = false
        lock.unlock()
        if wasTold { tellUser(false) }
    }

    /// The pump's heartbeat frame came: requests go to it again.
    public func onHeartbeat() {
        back("its heartbeat came")
    }

    /// A new link: requests go to the pump again, and what went unanswered on the last link says nothing of this one.
    public func onLinkUp() {
        back("a new link")
        lock.lock()
        unreachable = 0
        lock.unlock()
    }

    private func back(_ how: String) {
        lock.lock()
        let wasDown = isDown
        isDown = false
        lock.unlock()
        if !wasDown { return }
        log.info("Apex: the pump is back, \(how); requests go to it again")
        trace.event(.ble, "pump_back", ["how": how])
    }

    /// Requests in a row that reach nothing before the pump is taken as not working: one can be a busy stack.
    public static let unreachableBeforeDown = 3
}
