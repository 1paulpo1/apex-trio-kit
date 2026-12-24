/// One record of the pump's refill journal, newest first. `tubing`: a new reservoir and the tubing primed, the
/// pump then holds `fullReservoirUnits` less `units`. `cannula`: the cannula filled, out of the reservoir too.
public struct ApexRefillRecord: Equatable {

    /// Position in the answer, 0 the newest.
    public let index: Int
    /// The pump's stamp, see `ApexStamp`.
    public let clockSeconds: Int
    /// Primed, U.
    public let units: Double
    public let kind: Int
    /// True when the stamp has no date: the month or the day byte is zero.
    public let dateBroken: Bool

    public static let cannula = 0
    public static let tubing = 1

    /// What the pump holds when the piston is rolled back, before the tubing is primed, U.
    public static let fullReservoirUnits = 306.0

    enum Offset {

        static let stamp = 2
        static let units = 8
        static let kind = 10
    }

    public static let recordSize = 18

    /// The record, or nil when the frame is not one: an empty journal comes as a short frame.
    public static func decode(_ frame: ApexResponseFrame) -> ApexRefillRecord? {
        if frame.objectType != ApexProtocol.HistoryOpcode.refillHistory { return nil }
        if frame.raw.count < recordSize { return nil }
        return ApexRefillRecord(
            index: frame.recordIndex,
            clockSeconds: ApexStamp.clockSeconds(frame, Offset.stamp),
            units: Double(frame.u16le(Offset.units)) * ApexProtocol.doseScale,
            kind: frame.u16le(Offset.kind),
            dateBroken: frame.byteAt(Offset.stamp + 1) == 0 || frame.byteAt(Offset.stamp + 2) == 0
        )
    }
}
