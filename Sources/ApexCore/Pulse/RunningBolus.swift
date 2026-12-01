/// Is a bolus running now? Asked first at every reconciliation, see `Reconciliation`.
///
/// The problem. The pump writes the record of a bolus only after the bolus ends, and no field of
/// Status V1 or Status V2 tells that a bolus runs. While one runs, the pump's count already holds a
/// part of it that no record explains. Nothing can be checked against such a count, and a status
/// kept with it would count that part twice: once without the record, once more by the record.
///
/// When it applies. At every reconciliation, right after its first read, Status V1, before anything
/// else is read, settled or kept: the start, every heartbeat. Nothing is read around our own bolus, see `BolusCommand`.
///
/// The way out, by the delivery mechanics of the pump:
/// - Frames of a bolus on the air: our bolus runs, see `ApexBolusDelivery.bolusInProgress`. The
///   reconciliation is put off at once. The pump sends these frames only for our own bolus: a bolus of
///   another client, or from the pump's keys, sends none to us.
/// - No frames: the count of Status V1 tells. A running bolus adds a portion every second at the normal
///   bolus speed, every five seconds at the slow one, and the count takes a portion in one step. So the
///   count of the heartbeat is read again after `pauseMs`, or `slowPauseMs` at the slow speed (the
///   switch is in the same frame). It stood: no bolus runs. It moved: the move may be a basal portion, so
///   it is read once more after the same pause. It moved again: a bolus runs; basal never gives two
///   portions that close at any rate. It stood: that was basal, no bolus runs.
/// - No bolus runs: the last Status V1 read is the one the reconciliation goes by, see `quietStatus`.
/// - A temporary basal of 0 U/h delivers no basal at all: the first move is a bolus, two reads are enough.
/// - A read that is not answered counts as a bolus that runs: a mistake here only puts the
///   reconciliation off by one heartbeat.
public final class RunningBolus {

    private let log: ApexLog
    private let manager: ApexManager
    private let bolusDelivery: ApexBolusDelivery
    private let trace: ApexTrace
    private let time: ApexTime

    public init(_ log: ApexLog, _ manager: ApexManager, _ bolusDelivery: ApexBolusDelivery, _ trace: ApexTrace, _ time: ApexTime) {
        self.log = log
        self.manager = manager
        self.bolusDelivery = bolusDelivery
        self.trace = trace
        self.time = time
    }

    /// Nil when a bolus runs now, by the air and the count of `card`, the Status V1 just read, see the
    /// rules above; else the last Status V1 the check read, the one the reconciliation goes by: its count
    /// stood, and it is the nearest to the reads after it. `why` is told in the log.
    public func quietStatus(_ card: ApexPumpState.StatusCard, why: String) -> ApexPumpState.StatusCard? {
        if bolusDelivery.bolusInProgress {
            log.info("Apex: \(why): our bolus runs, its frames are on the air; no reconciliation at this heartbeat")
            trace.event(.state, "bolus_runs_check", ["why": why, "on_air": true, "runs": true])
            return nil
        }
        // Settings not read yet: the slow speed, the longer pause, is the safe one.
        let pause = card.settings?.lowBolusSpeed == false ? Self.pauseMs : Self.slowPauseMs
        let noBasal = card.status.tbrActive && card.status.tbrRate < ApexProtocol.halfStep
        var values = [card.deliveredTodayUnits]
        let reads = noBasal ? 1 : 2
        for _ in 1...reads {
            time.sleep(ms: pause)
            guard let last = manager.readStatus() else {
                told(why, values, pause, noBasal, runs: true, unanswered: true)
                return nil
            }
            values.append(last.deliveredTodayUnits)
            if !Self.moved(values) {
                told(why, values, pause, noBasal, runs: false)
                return last
            }
        }
        told(why, values, pause, noBasal, runs: true)
        return nil
    }

    /// The count moved between the last two reads by a step of the pump or more.
    static func moved(_ values: [Double]) -> Bool {
        values[values.count - 1] - values[values.count - 2] >= ApexProtocol.halfStep
    }

    private func told(_ why: String, _ values: [Double], _ pause: Int, _ noBasal: Bool, runs: Bool, unanswered: Bool = false) {
        let verdict: String
        if unanswered {
            verdict = "a read was not answered, taken as a bolus that runs"
        } else if runs {
            verdict = "a bolus runs, no reconciliation at this heartbeat"
        } else {
            verdict = "no bolus runs"
        }
        log.info("Apex: \(why): the pump's count \(Double(pause) / 1000.0) s apart: \(values) U\(noBasal ? ", no basal under a temporary basal of 0" : ""); \(verdict)")
        trace.event(.state, "bolus_runs_check", [
            "why": why, "values": values.map { "\($0)" }.joined(separator: " "), "pause": pause,
            "no_basal": noBasal, "runs": runs, "unanswered": unanswered
        ])
    }

    /// The pause between two reads at the normal bolus speed: past the second between its portions.
    public static let pauseMs = 2_000
    /// The pause at the slow bolus speed: past the five seconds between its portions.
    public static let slowPauseMs = 6_000
}
