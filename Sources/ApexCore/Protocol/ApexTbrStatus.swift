/// The last temporary basal command the pump accepted, read for the one thing Status V1 does not
/// carry: when it started. It stays the last command after the temporary basal ends; whether one
/// runs, and at what absolute rate, is Status V1's to say. The start is the status snapshot time
/// when the command came: the start of its minute, or the second of an event in it, never the
/// second of the command itself.
///
/// A pump that has had no temporary basal command yet, as after a reset, answers with the whole
/// frame of zeros: `decode` returns nil for it.
public struct ApexTbrStatus: Equatable {

    /// When it started: the pump's wall clock as a key, see `ApexStamp`. What tells a renewed temporary basal from the running one.
    public let startClockSeconds: Int
    /// The rate asked for, U/h, or nil when a percentage was asked for: then there is no rate here.
    public let rate: Double?
    /// The percentage asked for, or nil when a rate was asked for.
    public let percent: Int?
    /// Minutes it was started for, 0 when none.
    public let durationMinutes: Int
    /// Delivered so far, U.
    public let deliveredUnits: Double
    /// The frame as the pump sent it, for the store.
    public let raw: [UInt8]

    public init(startClockSeconds: Int, rate: Double?, percent: Int?, durationMinutes: Int, deliveredUnits: Double, raw: [UInt8]) {
        self.startClockSeconds = startClockSeconds
        self.rate = rate
        self.percent = percent
        self.durationMinutes = durationMinutes
        self.deliveredUnits = deliveredUnits
        self.raw = raw
    }

    /// What was asked for, with its unit, for logs.
    public var amountAsked: String { ApexTbrFields.amountText(rate: rate, percent: percent) }

    enum Offset {

        static let startClock = 2
        static let startClockRepeat = 9
        static let duration = 16
        static let mode = 15
        static let rate = 18
        static let delivered = 20
    }

    public static let frameSize = 28

    /// The whole frame of zeros: the pump has had no temporary basal command since a reset.
    public static func isNone(_ frame: ApexResponseFrame) -> Bool {
        frame.objectType == ApexProtocol.ReadOpcode.tbrActive && frame.raw.count >= frameSize && ApexTbrFields.payloadIsZeros(frame)
    }

    public static func decode(_ frame: ApexResponseFrame) -> ApexTbrStatus? {
        if frame.objectType != ApexProtocol.ReadOpcode.tbrActive { return nil }
        // A frame that carries no record is short; its record count says nothing.
        if frame.raw.count < frameSize || ApexTbrFields.payloadIsZeros(frame) { return nil }
        let startClock = ApexTbrFields.startClockOffset(frame, first: Offset.startClock, repeatOffset: Offset.startClockRepeat)
        // The mode says what the rate field holds, so it is read first.
        let absolute = frame.byteAt(Offset.mode) == Int(ApexProtocol.TbrPayload.modeAbsolute)
        let amount = frame.u16le(Offset.rate)
        return ApexTbrStatus(
            startClockSeconds: ApexStamp.clockSeconds(frame, startClock),
            rate: ApexTbrFields.rate(absolute: absolute, amount: amount),
            percent: ApexTbrFields.percent(absolute: absolute, amount: amount),
            durationMinutes: ApexTbrFields.minutes(frame.u16le(Offset.duration)),
            deliveredUnits: Double(frame.u16le(Offset.delivered)) * ApexProtocol.doseScale,
            raw: frame.raw
        )
    }
}

/// The pump's answer to the read of the last temporary basal command: `command` nil when it has had none since a reset.
public struct ApexLastTbrCommand: Equatable {

    public let command: ApexTbrStatus?
    public let raw: [UInt8]

    public init(command: ApexTbrStatus?, raw: [UInt8]) {
        self.command = command
        self.raw = raw
    }
}
