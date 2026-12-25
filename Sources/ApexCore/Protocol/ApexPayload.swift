/// The payloads of the control commands, built from the amounts the driver wants. An amount the wire
/// cannot carry, a dose or a rate past the pump's maximum or not a number, has no payload: nothing is
/// sent rather than a cut or wrapped one.
public enum ApexPayload {

    /// A bolus of `units`; nil when the pump cannot be given that dose.
    public static func bolus(_ units: Double) -> [UInt8]? {
        guard units.isFinite, units > 0,
              let steps = Rounding.nearestChecked(units / ApexProtocol.doseScale),
              steps >= 1, steps <= ApexProtocol.maximumDoseSteps
        else { return nil }
        return uint16(steps) + [0x00]
    }

    /// An absolute temporary basal of `rate` U/h for `quarterHours` quarter hours; nil when the pump
    /// cannot be given that rate or that length.
    public static func absoluteTbr(rate: Double, quarterHours: Int) -> [UInt8]? {
        guard rate.isFinite, rate >= 0, rate <= ApexProtocol.maximumTbrRate,
              quarterHours >= 0, quarterHours <= ApexProtocol.maximumTbrQuarterHours,
              let steps = Rounding.nearestChecked(rate / ApexProtocol.doseScale),
              steps >= 0, steps <= ApexProtocol.maximumDoseSteps
        else { return nil }
        return [ApexProtocol.TbrPayload.modeAbsolute, UInt8(quarterHours)] + uint16(steps)
    }

    /// The half hour rates of a basal profile, in order; nil when the pump cannot be given one of them.
    public static func basalProfile(_ rates: [Double]) -> [UInt8]? {
        var payload: [UInt8] = []
        payload.reserveCapacity(rates.count * 2)
        for rate in rates {
            guard rate.isFinite, rate >= 0, rate <= ApexProtocol.maximumBolusUnits,
                  let steps = Rounding.nearestChecked(rate / ApexProtocol.doseScale),
                  steps >= 0, steps <= ApexProtocol.maximumDoseSteps
            else { return nil }
            payload += uint16(steps)
        }
        return payload
    }

    /// The one byte of `ControlOpcode.setDelivery`: 0x01 stops delivery, 0x00 starts it.
    public static func delivery(stopped: Bool) -> [UInt8] {
        [stopped ? 0x01 : 0x00]
    }

    private static func uint16(_ value: Int) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]
    }
}
