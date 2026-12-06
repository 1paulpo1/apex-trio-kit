import Foundation
import LoopKit

/// Bridges the Apex adapter (written against an older LoopKit) to the current LoopKit
/// `DeviceManager`/`PumpManager` requirements. This is the adapter's only home for the
/// compatibility overloads and the compatibility `DoseEntry` initializer.
extension ApexPumpManager {
    /// The Apex screen uses the same threshold for its signal-loss highlight.
    public var inSignalLoss: Bool {
        guard let lastSync else { return false }
        return Date().timeIntervalSince(lastSync) > 12 * 60
    }

    /// The driver reports a pump that it cannot operate as unsupported.
    public var isInoperable: Bool {
        driver.pumpState.unsupported
    }

    public func enactBolus(
        decisionId _: UUID?,
        units: Double,
        activationType: BolusActivationType,
        completion: @escaping (PumpManagerError?) -> Void
    ) {
        enactBolus(units: units, activationType: activationType, completion: completion)
    }

    public func enactTempBasal(
        decisionId _: UUID?,
        unitsPerHour: Double,
        for duration: TimeInterval,
        completion: @escaping (PumpManagerError?) -> Void
    ) {
        enactTempBasal(unitsPerHour: unitsPerHour, for: duration, completion: completion)
    }
}

/// The Apex adapter predates the required `decisionId` on `DoseEntry`; the driver has no
/// decision identifiers of its own, so its rows are stored with a nil decision id.
extension DoseEntry {
    init(
        type: DoseType,
        startDate: Date,
        endDate: Date? = nil,
        value: Double,
        unit: DoseUnit,
        deliveredUnits: Double? = nil,
        description: String? = nil,
        syncIdentifier: String? = nil,
        scheduledBasalRate: LoopQuantity? = nil,
        insulinType: InsulinType? = nil,
        automatic: Bool? = nil,
        manuallyEntered: Bool = false,
        isMutable: Bool = false,
        wasProgrammedByPumpUI: Bool = false
    ) {
        self.init(
            type: type,
            startDate: startDate,
            endDate: endDate,
            value: value,
            unit: unit,
            decisionId: nil,
            deliveredUnits: deliveredUnits,
            description: description,
            syncIdentifier: syncIdentifier,
            scheduledBasalRate: scheduledBasalRate,
            insulinType: insulinType,
            automatic: automatic,
            manuallyEntered: manuallyEntered,
            isMutable: isMutable,
            wasProgrammedByPumpUI: wasProgrammedByPumpUI
        )
    }
}
