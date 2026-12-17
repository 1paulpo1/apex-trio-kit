import Foundation

/// A bolus, from the command to the pump's last word on it: sent, followed by its progress
/// frames, stopped on the user's say-so, and given up on when the link to the pump is lost.
public final class ApexBolusDelivery {

    private let log: ApexLog
    private let time: ApexTime
    private let exchange: ApexCommandPort
    private let timing: ApexBolusTiming

    public init(
        _ log: ApexLog, _ time: ApexTime, _ exchange: ApexCommandPort,
        timing: ApexBolusTiming = .default
    ) {
        self.log = log
        self.time = time
        self.exchange = exchange
        self.timing = timing
    }

    /// What the pump has reported delivered of the running bolus, U.
    @Atomic private var bolusDelivered = 0.0
    /// Set once the pump reports the running bolus as finished.
    @Atomic private var bolusFinished = false
    @Atomic private var inProgress = false
    /// The pump accepted the user's cancel: only that ends the watch over the bolus, and only then is a
    /// shortfall what was wanted. A cancel the pump did not answer leaves the bolus watched; what it
    /// delivered comes from its record, and a shortfall is told.
    @Atomic private var bolusCancelAccepted = false
    /// The user asked to stop the running bolus, whether the pump accepted it or not.
    @Atomic private var bolusCancelPressed = false
    @Atomic private var stopRequested = false
    /// The pump answered the bolus command with silence and no progress: it may hold the bolus.
    @Atomic private var uncertain = false
    private let stopLock = NSLock()
    /// Progress frames of the running bolus so far: the pump's word that it took the command, when it gave no other.
    @Atomic private var progressFrames = 0
    /// The pump's heartbeat that came while the bolus runs, phone clock; 0 when none waits.
    @Atomic private var heartbeatAtMs = 0

    /// True between asking for a bolus and learning what became of it.
    public var bolusInProgress: Bool { inProgress }

    @discardableResult
    public func requestStop() -> Bool {
        let active = inProgress && !bolusFinished && !bolusCancelAccepted
        stopLock.lock()
        stopRequested = true
        bolusCancelPressed = true
        stopLock.unlock()
        return active
    }

    public func clearStopRequest() {
        stopLock.lock()
        stopRequested = false
        bolusCancelPressed = false
        stopLock.unlock()
    }

    private func takeStopRequest() -> Bool {
        stopLock.lock()
        defer { stopLock.unlock() }
        let requested = stopRequested
        stopRequested = false
        bolusCancelPressed = requested
        return requested
    }

    /// The pump's heartbeat came at `atMs`. While our bolus runs there is no reconciliation: true then,
    /// and the heartbeat is noted for the caller of `bolus`, which answers it once the bolus is settled.
    /// False when no bolus of ours runs, or it is over (its completion frame or its accepted cancel came):
    /// the heartbeat is then answered as usual, in its turn behind the bolus command.
    public func heartbeatCame(atMs: Int) -> Bool {
        if !inProgress || bolusFinished || bolusCancelAccepted { return false }
        heartbeatAtMs = atMs
        return true
    }

    /// The heartbeat noted while the command was sent and the bolus never started (refused, or not taken):
    /// `bolus` returned before handing it on. Taken once; nil when none waits.
    public func takeNotedHeartbeat() -> Int? {
        let noted = heartbeatAtMs
        if noted == 0 { return nil }
        heartbeatAtMs = 0
        return noted
    }

    /// Deliver a bolus and follow it to the end. `onAccepted` is called the moment the pump accepts it,
    /// before anything can have been delivered: from then on the app counts the bolus whatever fails
    /// after. A pump that answers the command with silence may have taken it all the same: its
    /// progress frames, which follow the acceptance within a second or two, say so, and then the
    /// bolus is followed as an accepted one. What is reported is what the pump last said; the pump's
    /// record is read by the caller. A heartbeat that comes meanwhile is handed to `onHeartbeat`, which
    /// only notes it: nothing is read of the pump while the bolus runs.
    ///
    /// "A bolus runs" is a state of the whole driver: nothing is asked of the pump in it, neither a
    /// reconciliation nor a journal. Four things end it: the completion frame, the accepted cancel, the
    /// lost link, or the time the bolus takes by its ordered dose, `durationMs` from the acceptance (see
    /// `BolusTiming`), and `BolusTiming.afterEndMs` more, when its frames were lost on the way. That
    /// deadline moves to the moment the delivered amount advances, plus `BolusTiming.afterEndMs` and
    /// `BolusTiming.slowPortionMs`, for each advance still below the ordered dose. After a
    /// lost link the pump goes on: what it delivered comes from its record at the next reconciliation.
    public func bolus(
        units: Double,
        durationMs: Int,
        onAccepted: (Int) -> Void,
        onUncertain: @escaping (Int) -> Void = { _ in },
        onProgress: (Double) -> Void,
        onHeartbeat: (Int) -> Void
    ) -> ApexBolusOutcome {
        bolusDelivered = 0.0
        bolusFinished = false
        bolusCancelAccepted = false
        bolusCancelPressed = false
        progressFrames = 0
        heartbeatAtMs = 0
        uncertain = false
        guard let payload = ApexPayload.bolus(units) else {
            log.error("Apex: the bolus of \(units) U cannot be carried by the pump")
            return .notSent
        }
        inProgress = true
        defer { inProgress = false }

        if takeStopRequest() {
            return .cancelledBeforeSend
        }
        let sentAt = time.nowMs()
        let answer = exchange.sendControlAndWait(
            ApexProtocol.ControlOpcode.bolus, payload: payload, group: ApexProtocol.groupControl
        )
        if answer == .refused { return .refused }
        // The time to a first progress frame is counted from the pump's acceptance.
        let acceptedAt = time.uptimeMs()
        var overBy = acceptedAt + durationMs + BolusTiming.afterEndMs
        var extendedTo = 0.0
        if answer == .none {
            let until = acceptedAt + timing.firstProgressWaitMs
            while progressFrames == 0 && !bolusFinished && time.uptimeMs() < until { time.sleep(ms: timing.pollMs) }
            if progressFrames == 0 && !bolusFinished {
                uncertain = true
                onUncertain(sentAt)
                log.warn("Apex: the pump did not answer the bolus command and sent no progress: the delivery is uncertain")
            } else {
                log.warn("Apex: the pump did not answer the bolus command but delivers: its progress frames came")
                onAccepted(time.nowMs())
            }
        } else {
            onAccepted(time.nowMs())
        }
        // Nothing was reported in the uncertain case, so the starting point is not reported as progress.
        var lastReported = uncertain ? bolusDelivered : -1.0
        while !bolusFinished && !bolusCancelAccepted {
            let delivered = bolusDelivered
            if delivered > extendedTo && delivered < units {
                extendedTo = delivered
                overBy = max(overBy, time.uptimeMs() + BolusTiming.afterEndMs + BolusTiming.slowPortionMs)
            }
            if delivered != lastReported {
                lastReported = delivered
                onProgress(delivered)
            }
            if (bolusCancelPressed || uncertain) && !bolusCancelAccepted {
                let answer = exchange.sendControlAndWait(
                    ApexProtocol.ControlOpcode.cancelBolus, payload: [0x00, 0x00], group: ApexProtocol.groupQuery
                )
                if answer == .accepted {
                    bolusCancelAccepted = true
                    continue
                } else {
                    log.error("Apex: the pump did not accept the cancel, the bolus goes on being watched")
                }
            }
            let heartbeat = heartbeatAtMs
            if heartbeat != 0 {
                heartbeatAtMs = 0
                onHeartbeat(heartbeat)
                continue
            }
            if !exchange.linked {
                log.warn("Apex: the link was lost during the bolus of \(units) U, it is left to the record")
                break
            }
            // No completion frame and no cancel: the bolus is over by its ordered dose, and its record written.
            if time.uptimeMs() >= overBy {
                log.warn("Apex: the bolus of \(units) U is over by its time, its completion frame did not come")
                break
            }
            time.sleep(ms: timing.pollMs)
        }
        // The completion frame carries a little more than the last progress frame: reported once more.
        if bolusDelivered != lastReported { onProgress(bolusDelivered) }
        // A heartbeat noted just before the end, which the loop above did not get to: served here, before the record.
        let late = heartbeatAtMs
        if late != 0 {
            heartbeatAtMs = 0
            onHeartbeat(late)
        }
        let delivered = ApexBolusOutcome.Delivered(
            reportedUnits: bolusDelivered,
            cancelled: bolusCancelAccepted,
            completed: bolusFinished,
            frames: progressFrames,
            cancelPressed: bolusCancelPressed
        )
        if uncertain && !bolusFinished { return .uncertain(delivered) }
        return .delivered(delivered)
    }

    /// A progress frame of the running bolus.
    public func onProgress(_ frame: ApexResponseFrame) {
        if !frame.has(2, 2) { return }
        if !inProgress {
            // Another client's bolus on the same pump.
            log.debug("Apex: bolus progress while no bolus of ours is running, ignored")
            return
        }
        let delivered = Double(frame.u16le(2)) * ApexProtocol.doseScale
        bolusDelivered = delivered
        progressFrames += 1
        exchange.noteUnaskedFrame()
        log.debug("Apex: bolus progress \(delivered) U")
    }

    /// The completion frame of the running bolus.
    public func onCompleted(_ frame: ApexResponseFrame) {
        if !inProgress {
            log.debug("Apex: bolus completion while no bolus of ours is running, ignored")
            return
        }
        if frame.has(2, 2) { bolusDelivered = Double(frame.u16le(2)) * ApexProtocol.doseScale }
        bolusFinished = true
        exchange.noteUnaskedFrame()
        log.debug("Apex: bolus finished at \(bolusDelivered) U")
    }
}
