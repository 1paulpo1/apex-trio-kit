/// One basal profile stored in the pump: 48 half hour rates.
public struct ApexBasalProfile: Equatable, Hashable {

    /// Slot in the pump, 0 based.
    public let index: Int
    /// U/h, slot 0 starting at midnight.
    public let rates: [Double]

    public init(index: Int, rates: [Double]) {
        self.index = index
        self.rates = rates
    }

    /// U per day.
    public var dailyUnits: Double { rates.reduce(0, +) * 0.5 }

    public static let frameSize = 6 + 2 * ApexProtocol.basalSlots + 2
    private static let ratesOffset = 6

    /// The profile, or nil when the frame is not one.
    public static func decode(_ frame: ApexResponseFrame) -> ApexBasalProfile? {
        if frame.objectType != ApexProtocol.ReadOpcode.basalProfiles { return nil }
        if frame.raw.count < frameSize { return nil }
        let rates = (0..<ApexProtocol.basalSlots).map { slot -> Double in
            let base = ratesOffset + 2 * slot
            let raw = Int(frame.raw[base]) | (Int(frame.raw[base + 1]) << 8)
            return Double(raw) * ApexProtocol.doseScale
        }
        return ApexBasalProfile(index: frame.recordIndex, rates: rates)
    }
}
