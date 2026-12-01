/// What the three temporary basal frames tell alike: the last command, the last finished one and a journal record.
enum ApexTbrFields {

    private static let clockBytes = 6

    /// The rate of a temporary basal asked as one, U/h; nil when it was asked as a percentage.
    static func rate(absolute: Bool, amount: Int) -> Double? {
        absolute ? Double(amount) * ApexProtocol.doseScale : nil
    }

    /// The percentage of a temporary basal asked as one; nil when it was asked as a rate.
    static func percent(absolute: Bool, amount: Int) -> Int? {
        absolute ? nil : amount
    }

    /// Minutes of a duration given in the pump's steps.
    static func minutes(_ steps: Int) -> Int {
        steps * ApexProtocol.TbrPayload.durationUnitMinutes
    }

    /// What was asked for, with its unit, for logs.
    static func amountText(rate: Double?, percent: Int?) -> String {
        if let rate { return "\(rate) U/h" }
        if let percent { return "\(percent) %" }
        return "none"
    }

    /// Which of a frame's two start clocks to read: the one at `repeatOffset` when the one at `first` is empty.
    static func startClockOffset(_ frame: ApexResponseFrame, first: Int, repeatOffset: Int) -> Int {
        (0..<clockBytes).allSatisfy { frame.byteAt(first + $0) == 0 } ? repeatOffset : first
    }

    /// True when every byte between the frame head and the CRC is zero: the pump's "nothing yet" answer.
    static func payloadIsZeros(_ frame: ApexResponseFrame) -> Bool {
        let start = ApexResponseFrame.indexOffset + 1
        let end = frame.raw.count - ApexResponseFrame.crcBytes
        guard start < end else { return true }
        return frame.raw[start..<end].allSatisfy { $0 == 0 }
    }
}
