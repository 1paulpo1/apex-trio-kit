/// The pump's own settings. The pump takes them only as a whole block, so a change is made to the
/// block read back from Status V1 and written whole; Status V1 reports every field but
/// `alarmDuration`.
public struct ApexSettings: Equatable, Codable {

    public var lowBolusSpeed: Bool
    public var keypadLock: Bool
    public var autoOff: Bool
    public var basalPatterns: Bool
    public var dailyLimitEnabled: Bool
    /// English, else Russian.
    public var english: Bool
    /// One of `alarmTypeSound` and its neighbours.
    public var alarmSignalType: Int
    /// The pump's own level, 0 the darkest.
    public var brightnessLevel: Int
    public var autoOffHours: Int
    /// Low insulin warning, U.
    public var lowInsulinUnits: Int
    /// Low insulin warning, half hours.
    public var lowInsulinHalfHours: Int
    public var extendedBolusAllowed: Bool
    public var bgReminder: Bool
    /// Not reported by the pump: the driver remembers what it last wrote, see `decode`.
    public var alarmDuration: Int
    /// Tenths of a second.
    public var screenTimeoutRaw: Int
    /// U.
    public var dailyLimitUnits: Int
    /// Raw units of 0.025 U/h.
    public var maxBasalRaw: Int
    /// Raw units of 0.025 U.
    public var maxBolusRaw: Int

    public init(
        lowBolusSpeed: Bool,
        keypadLock: Bool,
        autoOff: Bool,
        basalPatterns: Bool,
        dailyLimitEnabled: Bool,
        english: Bool,
        alarmSignalType: Int,
        brightnessLevel: Int,
        autoOffHours: Int,
        lowInsulinUnits: Int,
        lowInsulinHalfHours: Int,
        extendedBolusAllowed: Bool,
        bgReminder: Bool,
        alarmDuration: Int,
        screenTimeoutRaw: Int,
        dailyLimitUnits: Int,
        maxBasalRaw: Int,
        maxBolusRaw: Int
    ) {
        self.lowBolusSpeed = lowBolusSpeed
        self.keypadLock = keypadLock
        self.autoOff = autoOff
        self.basalPatterns = basalPatterns
        self.dailyLimitEnabled = dailyLimitEnabled
        self.english = english
        self.alarmSignalType = alarmSignalType
        self.brightnessLevel = brightnessLevel
        self.autoOffHours = autoOffHours
        self.lowInsulinUnits = lowInsulinUnits
        self.lowInsulinHalfHours = lowInsulinHalfHours
        self.extendedBolusAllowed = extendedBolusAllowed
        self.bgReminder = bgReminder
        self.alarmDuration = alarmDuration
        self.screenTimeoutRaw = screenTimeoutRaw
        self.dailyLimitUnits = dailyLimitUnits
        self.maxBasalRaw = maxBasalRaw
        self.maxBolusRaw = maxBolusRaw
    }

    /// True when every field the pump reports back matches `other`; `alarmDuration` is never reported, so it is left out.
    public func mirroredFieldsMatch(_ other: ApexSettings) -> Bool {
        var mine = self
        mine.alarmDuration = other.alarmDuration
        return mine == other
    }

    /// The settings `change` makes of this block, or nil when it changes nothing.
    ///
    /// Uses the whole block, not `mirroredFieldsMatch`: `alarmDuration` is not reported by the pump,
    /// and a change of it alone is still a write.
    public func changing(_ change: (inout ApexSettings) -> Void) -> ApexSettings? {
        var wanted = self
        change(&wanted)
        return wanted == self ? nil : wanted
    }

    public func toPayload() -> [UInt8] {
        var payload = [UInt8](repeating: 0, count: Payload.payloadLength)
        var switches = 0
        if lowBolusSpeed { switches |= Self.bitLowBolusSpeed }
        if keypadLock { switches |= Self.bitKeypadLock }
        if autoOff { switches |= Self.bitAutoOff }
        if basalPatterns { switches |= Self.bitBasalPatterns }
        if dailyLimitEnabled { switches |= Self.bitDailyLimit }
        if english { switches |= Self.bitEnglish }

        var bolusTypes = 0
        if extendedBolusAllowed { bolusTypes |= Self.bolusTypeExtended }
        if bgReminder { bolusTypes |= Self.bolusTypeBgReminder }

        payload[Payload.switches] = UInt8(truncatingIfNeeded: switches)
        payload[Payload.alarmSignalType] = UInt8(truncatingIfNeeded: alarmSignalType)
        payload[Payload.brightness] = UInt8(truncatingIfNeeded: brightnessLevel)
        payload[Payload.autoOffHours] = UInt8(truncatingIfNeeded: autoOffHours)
        payload[Payload.lowInsulinUnits] = UInt8(truncatingIfNeeded: lowInsulinUnits)
        payload[Payload.lowInsulinHalfHours] = UInt8(truncatingIfNeeded: lowInsulinHalfHours)
        payload[Payload.bolusTypes] = UInt8(truncatingIfNeeded: bolusTypes)
        payload[Payload.alarmDuration] = UInt8(truncatingIfNeeded: alarmDuration)
        Self.putU16(&payload, Payload.screenTimeout, screenTimeoutRaw)
        Self.putU16(&payload, Payload.dailyLimitUnits, dailyLimitUnits)
        Self.putU16(&payload, Payload.maxBasal, maxBasalRaw)
        Self.putU16(&payload, Payload.maxBolus, maxBolusRaw)
        return payload
    }

    /// Where each field sits in the block the settings write carries.
    public enum Payload {

        public static let payloadLength = 16
        static let switches = 0
        static let alarmSignalType = 1
        static let brightness = 2
        static let autoOffHours = 3
        static let lowInsulinUnits = 4
        static let lowInsulinHalfHours = 5
        static let bolusTypes = 6
        static let alarmDuration = 7
        static let screenTimeout = 8
        static let dailyLimitUnits = 10
        static let maxBasal = 12
        static let maxBolus = 14
    }

    /// Where the settings block sits inside Status V1.
    enum StatusOffset {

        static let alarmSignalType = 3
        static let lowBolusSpeed = 4
        static let brightness = 5
        static let bolusTypes = 6
        static let keypadLock = 7
        static let autoOff = 8
        static let autoOffHours = 9
        static let lowInsulinUnits = 10
        static let lowInsulinHalfHours = 11
        static let basalPatterns = 12
        static let dailyLimitEnabled = 15
        static let screenTimeout = 16
        static let dailyLimitUnits = 22
        static let maxBasal = 26
        static let maxBolus = 28
        static let language = 52
    }

    public static let bitLowBolusSpeed = 0x01
    public static let bitKeypadLock = 0x02
    public static let bitAutoOff = 0x04
    public static let bitBasalPatterns = 0x08
    public static let bitDailyLimit = 0x20
    public static let bitEnglish = 0x40
    public static let bolusTypeExtended = 0x01
    public static let bolusTypeBgReminder = 0x02

    /// How far Status V1 shifts the bolus type bits up against the block written.
    public static let bolusTypesStatusShift = 1

    /// Alarm signal type values.
    public static let alarmTypeSound = 0
    public static let alarmTypeVibration = 1
    public static let alarmTypeBoth = 2

    /// Alarm signal duration values.
    public static let alarmDurationLong = 0
    public static let alarmDurationNormal = 1
    public static let alarmDurationShort = 2

    /// The pump menu's range for the low insulin warning, U.
    public static let lowInsulinUnitsRange = 5...50

    /// The pump menu's screen-off choices: seconds paired with the raw deciseconds written.
    public static let screenTimeoutOptions: [(seconds: Int, raw: Int)] = [
        (15, 150), (30, 300), (60, 600), (180, 1800)
    ]

    private static func putU16(_ payload: inout [UInt8], _ offset: Int, _ value: Int) {
        payload[offset] = UInt8(value & 0xFF)
        payload[offset + 1] = UInt8((value >> 8) & 0xFF)
    }

    /// The settings out of a Status V1 frame, or nil when it is too short for them.
    ///
    /// - Parameter alarmDuration: the one field Status V1 does not carry, as last written, kept by the driver
    public static func decode(_ frame: ApexResponseFrame, alarmDuration: Int) -> ApexSettings? {
        if !frame.has(StatusOffset.language) { return nil }
        func switchAt(_ offset: Int) -> Bool { frame.byteAt(offset) != 0 }
        let bolusTypes = frame.byteAt(StatusOffset.bolusTypes) >> bolusTypesStatusShift
        return ApexSettings(
            lowBolusSpeed: switchAt(StatusOffset.lowBolusSpeed),
            keypadLock: switchAt(StatusOffset.keypadLock),
            autoOff: switchAt(StatusOffset.autoOff),
            basalPatterns: switchAt(StatusOffset.basalPatterns),
            dailyLimitEnabled: switchAt(StatusOffset.dailyLimitEnabled),
            english: switchAt(StatusOffset.language),
            alarmSignalType: frame.byteAt(StatusOffset.alarmSignalType),
            brightnessLevel: frame.byteAt(StatusOffset.brightness),
            autoOffHours: frame.byteAt(StatusOffset.autoOffHours),
            lowInsulinUnits: frame.byteAt(StatusOffset.lowInsulinUnits),
            lowInsulinHalfHours: frame.byteAt(StatusOffset.lowInsulinHalfHours),
            extendedBolusAllowed: bolusTypes & bolusTypeExtended != 0,
            bgReminder: bolusTypes & bolusTypeBgReminder != 0,
            alarmDuration: alarmDuration,
            screenTimeoutRaw: frame.u16le(StatusOffset.screenTimeout),
            dailyLimitUnits: frame.u16le(StatusOffset.dailyLimitUnits),
            maxBasalRaw: frame.u16le(StatusOffset.maxBasal),
            maxBolusRaw: frame.u16le(StatusOffset.maxBolus)
        )
    }
}
