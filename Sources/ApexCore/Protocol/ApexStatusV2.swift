/// The pump's second status: its own insulin on board and the battery voltage.
public struct ApexStatusV2: Equatable {

    /// Insulin on board as the pump itself counts it, U.
    public let activeInsulinUnits: Double
    /// V.
    public let batteryVolts: Double

    public init(activeInsulinUnits: Double, batteryVolts: Double) {
        self.activeInsulinUnits = activeInsulinUnits
        self.batteryVolts = batteryVolts
    }

    /// Charge, percent, derived from the voltage: the pump reports no percentage.
    public var batteryPercent: Int {
        let percent = (batteryVolts - Self.batteryEmptyVolts) * Self.batteryPercentPerVolt
        return min(max(Rounding.nearestChecked(percent) ?? 0, 0), 100)
    }

    enum Offset {

        static let activeInsulin = 2
        static let batteryVoltage = 5
    }

    /// The voltage the battery shows as empty at; the pump reports volts only, the percentage is a straight line from here.
    public static let batteryEmptyVolts = 1.2305

    /// How many percent the charge scale moves per volt.
    public static let batteryPercentPerVolt = 350.0

    public static func decode(_ frame: ApexResponseFrame) -> ApexStatusV2? {
        if frame.objectType != ApexProtocol.ReadOpcode.statusV2 { return nil }
        if !frame.has(Offset.batteryVoltage) { return nil }
        if !frame.has(Offset.activeInsulin, 2) { return nil }
        return ApexStatusV2(
            activeInsulinUnits: Double(frame.u16le(Offset.activeInsulin)) * ApexProtocol.doseScale,
            batteryVolts: Double(frame.byteAt(Offset.batteryVoltage)) * ApexProtocol.batteryVoltageScale
        )
    }
}
