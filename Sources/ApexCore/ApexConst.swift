/// The driver's own constants: how long it waits for the pump and how many times it tries.
/// What the pump defines is in `ApexProtocol`.
public enum ApexConst {

    /// The protocol from which the pump can be given a Bluetooth password.
    public static let passwordProtocolMajor = 4
    public static let passwordProtocolMinor = 12

    /// The periods of the heartbeat the user can choose, minutes. Each of them divides the half hour,
    /// so the grid of the heartbeat holds :00 and :30, and a heartbeat comes at the pump's midnight.
    /// The period is set on every link, since the pump takes it from whichever client set it last.
    public static let heartbeatPeriods = [2, 3, 5, 6]

    /// How much the reservoir has to grow since the status kept to be taken as a refill, U. The pump
    /// only takes insulin out, so a growth is a refill; the margin keeps a wrong read of the level
    /// from making one.
    public static let refillMinUnits = 5.0

    /// The refill journal is read once in each half hour of the clock, see `RefillJournal`.
    public static let refillReadEveryMs = 30 * 60_000

    /// How long after a growth of the reservoir the refill journal is read at every heartbeat, waiting for its record.
    public static let refillWatchMs = 30 * 60_000

    /// The period of the heartbeat until the user chooses another, minutes.
    public static let heartbeatPeriodDefault = 5

    /// The heartbeat period the setting `chosen` stands for: one of `heartbeatPeriods`, else the default.
    public static func heartbeatPeriod(_ chosen: Int) -> Int {
        heartbeatPeriods.contains(chosen) ? chosen : heartbeatPeriodDefault
    }

    /// The pump profile slot that holds the app's basal schedule. The app owns the schedule;
    /// profiles stored in the pump are not offered.
    public static let driverProfileIndex = 0

    /// Refusals of the Bluetooth password before the driver stops asking: a refusal does not improve with tries.
    public static let authMaxAttempts = 10

    /// How long the pump may take to answer a request: three times the slowest burst.
    public static let commandTimeoutMs = 9_000

    /// The least time between the last frame the pump answered and the next request.
    /// Counted from the frame, not from the request.
    public static let requestGapMs = 2_100

    /// The window kept clear around the pump's next heartbeat, which comes on its beat to within half
    /// a second: a request met by it lost its answer, or the heartbeat was lost. No request starts
    /// this long before the heartbeat is due...
    public static let heartbeatClearBeforeMs = 1_500

    /// ...until it came, or this long after it was due.
    public static let heartbeatClearAfterMs = 700

    /// The pump's heartbeat comes on second 0 of its clock, and reaches the phone this much later.
    public static let heartbeatLatencyMs = 300

    /// How far the pump's clock, as its heartbeat shows it, may be off before the clock is written again.
    public static let clockErrorLimitMs = 500

    /// How long after the link comes up the first request waits: the pump ignores requests for a moment after connecting.
    public static let firstRequestSettleMs = 3_000

    /// The wait between checks that a control command took: the status follows the acknowledgement by a couple of seconds.
    public static let effectPollIntervalMs = 1_500

    /// How many times to re-read the status while waiting for a control command to take effect.
    public static let effectPollAttempts = 8
}
