/// One bolus record of the pump's history. Asked and delivered amounts are kept apart, so that a
/// bolus cut short is recorded at what it delivered; an extended part is read as well, so that an
/// extended bolus given on the pump is not lost.
///
/// A broken answer. A cell read while the pump writes it may come with a valid CRC and zeros from some
/// byte to the end: so the date may be gone, or the amounts, or both. Told by `flickers`; such an answer
/// is read again. The next read of the cell shows the record.
public struct ApexBolusRecord: Equatable, Hashable {

    /// Position in the answer, 0 the newest; reused by the pump, never an identity.
    public let index: Int
    /// The pump's stamp: its wall clock as a key, see `ApexStamp`. The minute is
    /// the minute the bolus started; the seconds are the record's place in that minute, not a time.
    public let clockSeconds: Int
    public let rawRequested: Int
    public let rawDelivered: Int
    public let rawExtendedRequested: Int
    public let rawExtendedDelivered: Int
    /// True when the stamp has no date: the month or the day byte is zero.
    public let dateBroken: Bool

    public init(
        index: Int,
        clockSeconds: Int,
        rawRequested: Int,
        rawDelivered: Int,
        rawExtendedRequested: Int = 0,
        rawExtendedDelivered: Int = 0,
        dateBroken: Bool = false
    ) {
        self.index = index
        self.clockSeconds = clockSeconds
        self.rawRequested = rawRequested
        self.rawDelivered = rawDelivered
        self.rawExtendedRequested = rawExtendedRequested
        self.rawExtendedDelivered = rawExtendedDelivered
        self.dateBroken = dateBroken
    }

    /// Asked for as an immediate bolus, U.
    public var requestedUnits: Double { Double(rawRequested) * ApexProtocol.doseScale }

    /// Delivered immediately, U.
    public var deliveredUnits: Double { Double(rawDelivered) * ApexProtocol.doseScale }

    /// Asked for as an extended part, U; zero for a standard bolus.
    public var extendedRequestedUnits: Double { Double(rawExtendedRequested) * ApexProtocol.doseScale }

    /// Delivered by the extended part, U.
    public var extendedDeliveredUnits: Double { Double(rawExtendedDelivered) * ApexProtocol.doseScale }

    public var totalDeliveredUnits: Double { deliveredUnits + extendedDeliveredUnits }

    /// True when a part of the bolus delivered more than it asked for, rounded up to the pump's step.
    /// An app may ask for a dose that is not a whole number of steps: the pump gives it rounded up to
    /// its step and records what it gave (asked 2.625 U, delivered 2.65 U). Above that the pump never
    /// gives. A faulty cell may hold more: a new stamp over the amounts of an old record, so the asked and
    /// the delivered amount come from two boluses. A part that asked for nothing is left out: a cancel
    /// sent with no bolus running leaves "asked 0, delivered 0.05", see `flickers`.
    public var deliveredAboveAsked: Bool {
        (rawRequested != 0 && rawDelivered > Self.roundedUpToStep(rawRequested)) ||
            (rawExtendedRequested != 0 && rawExtendedDelivered > Self.roundedUpToStep(rawExtendedRequested))
    }

    /// True for an extended or a dual bolus.
    public var carriesExtendedPart: Bool { rawExtendedRequested != 0 || rawExtendedDelivered != 0 }

    /// True for a record that looks flickering: a cell read while the pump wrote it, zeros from some byte to
    /// the end, so no date or nothing delivered. A bolus that delivered nothing leaves no record. It is told by
    /// one thing only: it does not come again, so the answer is read again. One that comes the same at every
    /// read is a faulty cell. A record that asked nothing but delivered (a cancel sent with no bolus running
    /// leaves "asked 0, delivered 0.05") is a real one.
    public var flickers: Bool {
        dateBroken || (rawDelivered == 0 && rawExtendedDelivered == 0)
    }

    private static let timestampOffset = 6
    private static let requestedOffset = 12
    private static let deliveredOffset = 14
    private static let extendedRequestedOffset = 16
    private static let extendedDeliveredOffset = 18
    public static let frameSize = 22

    /// The record, or nil when the frame is not one; the periodic search and the full history carry the same layout.
    public static func decode(_ frame: ApexResponseFrame) -> ApexBolusRecord? {
        if frame.objectType != ApexProtocol.HistoryOpcode.latestBolus &&
            frame.objectType != ApexProtocol.HistoryOpcode.bolusHistory {
            return nil
        }
        if frame.raw.count < frameSize { return nil }
        let clockOffset = timestampOffset - ApexResponseFrame.dataBaseOffset
        return ApexBolusRecord(
            index: frame.recordIndex,
            clockSeconds: ApexStamp.clockSeconds(frame, clockOffset),
            rawRequested: u16(frame, requestedOffset),
            rawDelivered: u16(frame, deliveredOffset),
            rawExtendedRequested: u16(frame, extendedRequestedOffset),
            rawExtendedDelivered: u16(frame, extendedDeliveredOffset),
            dateBroken: frame.raw[timestampOffset + 1] == 0 || frame.raw[timestampOffset + 2] == 0
        )
    }

    /// Below 1 U the pump's step is 0.025 U, up to 15 U it is 0.05 U, above that 0.1 U; in raw units of 0.025 U.
    private static let oneUnitRaw = 40
    private static let fifteenUnitsRaw = 600

    /// `raw` rounded up to the step the pump gives a dose of that size in.
    public static func roundedUpToStep(_ raw: Int) -> Int {
        let step =
            if raw < oneUnitRaw {
                1
            } else if raw <= fifteenUnitsRaw {
                2
            } else {
                4
            }
        return (raw + step - 1) / step * step
    }

    private static func u16(_ frame: ApexResponseFrame, _ frameOffset: Int) -> Int {
        Int(frame.raw[frameOffset]) | (Int(frame.raw[frameOffset + 1]) << 8)
    }
}
