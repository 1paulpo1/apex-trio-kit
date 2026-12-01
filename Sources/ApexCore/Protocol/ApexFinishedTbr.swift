/// The pump's answer to the read of the last finished temporary basal: `finished` nil when none has finished since a reset.
public struct ApexFinishedTbrAnswer: Equatable {

    public let finished: ApexFinishedTbr?

    public init(finished: ApexFinishedTbr?) {
        self.finished = finished
    }
}

/// The last temporary basal that finished: when it really ended and how, for closing a temporary
/// basal that ended between two looks at the pump. Never the one running now. The end is the
/// status snapshot time when the cancel came, the start of its minute as a rule, not the second of
/// the cancel.
///
/// A pump on which no temporary basal has finished yet, as after a reset, answers with the whole
/// frame of zeros, not with a short one: `decode` returns nil for it.
public struct ApexFinishedTbr: Equatable {

    public let result: Int
    /// When it started: the pump's wall clock as a key, see `ApexStamp`.
    public let startClockSeconds: Int
    /// When it ended, the same way.
    public let endClockSeconds: Int
    /// U/h, or nil when it was started as a percentage.
    public let rate: Double?
    /// Or nil when it was started as a rate.
    public let percent: Int?
    public let durationMinutes: Int
    /// What it delivered, U.
    public let deliveredUnits: Double

    public init(
        result: Int,
        startClockSeconds: Int,
        endClockSeconds: Int,
        rate: Double?,
        percent: Int?,
        durationMinutes: Int,
        deliveredUnits: Double
    ) {
        self.result = result
        self.startClockSeconds = startClockSeconds
        self.endClockSeconds = endClockSeconds
        self.rate = rate
        self.percent = percent
        self.durationMinutes = durationMinutes
        self.deliveredUnits = deliveredUnits
    }

    /// It ran for its whole duration.
    public var completed: Bool { result == Offset.resultCompleted }

    /// What it was started at, with its unit, for logs.
    public var amountAsked: String { ApexTbrFields.amountText(rate: rate, percent: percent) }

    /// How it ended, for logs.
    public var resultText: String {
        switch result {
        case Offset.resultCompleted: return "ran to its end"
        case Offset.resultCancelledOnPump: return "cancelled on the pump"
        case Offset.resultCancelledByCommand: return "cancelled by a command"
        default: return "result \(result)"
        }
    }

    enum Offset {

        static let result = 2
        static let resultCompleted = 0x01
        static let resultCancelledOnPump = 0x02
        static let resultCancelledByCommand = 0x03
        static let startClock = 3
        static let startClockRepeat = 9
        static let mode = 15
        static let duration = 16
        static let rate = 18
        static let endClock = 20
        static let delivered = 26
    }

    public static let frameSize = 34

    public static func decode(_ frame: ApexResponseFrame) -> ApexFinishedTbr? {
        if frame.objectType != ApexProtocol.ReadOpcode.tbrFinished { return nil }
        // A pump with nothing finished answers short, or with a whole frame of zeros.
        if frame.raw.count < frameSize || ApexTbrFields.payloadIsZeros(frame) { return nil }
        let startClock = ApexTbrFields.startClockOffset(frame, first: Offset.startClock, repeatOffset: Offset.startClockRepeat)
        let absolute = frame.byteAt(Offset.mode) == Int(ApexProtocol.TbrPayload.modeAbsolute)
        let amount = frame.u16le(Offset.rate)
        return ApexFinishedTbr(
            result: frame.byteAt(Offset.result),
            startClockSeconds: ApexStamp.clockSeconds(frame, startClock),
            endClockSeconds: ApexStamp.clockSeconds(frame, Offset.endClock),
            rate: ApexTbrFields.rate(absolute: absolute, amount: amount),
            percent: ApexTbrFields.percent(absolute: absolute, amount: amount),
            durationMinutes: ApexTbrFields.minutes(frame.u16le(Offset.duration)),
            deliveredUnits: Double(frame.u16le(Offset.delivered)) * ApexProtocol.doseScale
        )
    }
}
