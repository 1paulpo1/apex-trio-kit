/// The pump's firmware and protocol versions.
public struct ApexVersion: Equatable {

    /// The firmware as the pump shows it, most significant part first, without the empty leading parts.
    public let firmware: [Int]
    public let protocolMajor: Int
    public let protocolMinor: Int
    /// Two bytes not decoded, kept for the log.
    public let unknown: [Int]

    public init(firmware: [Int], protocolMajor: Int, protocolMinor: Int, unknown: [Int]) {
        self.firmware = firmware
        self.protocolMajor = protocolMajor
        self.protocolMinor = protocolMinor
        self.unknown = unknown
    }

    public var firmwareText: String { firmware.map(String.init).joined(separator: ".") }

    public var protocolText: String { "\(protocolMajor).\(protocolMinor)" }

    /// Whether the protocol is `major`.`minor` or newer.
    public func protocolAtLeast(_ major: Int, _ minor: Int) -> Bool {
        protocolMajor > major || (protocolMajor == major && protocolMinor >= minor)
    }

    /// The least minor of protocol 4 the driver works with.
    public static let minimumProtocolMinor = 10
    /// The most minor of protocol 4 the driver works with.
    public static let maximumProtocolMinor = 12

    /// True when the driver works with this pump: protocol 4.10, 4.11, or 4.12 only. From 4.10 on the pump
    /// gives the daily statistics and the temporary basal marks, and the account rests on them. A newer
    /// protocol is not supported: the driver does not know what it changed.
    public var supported: Bool {
        protocolMajor == 4
            && protocolMinor >= Self.minimumProtocolMinor
            && protocolMinor <= Self.maximumProtocolMinor
    }

    /// True when the pump answers Status V2 (0x0C): protocol 4.11 or newer. A 4.10 pump never answers it,
    /// so it is not asked; its battery comes from Status V1, in quarters.
    public var hasStatusV2: Bool { protocolAtLeast(4, 11) }

    /// True when the pump writes the stamps of its records as decimal digits: protocol 4.10. A newer one
    /// writes them plain. See `ApexStamp`.
    public var stampsInDigits: Bool { !protocolAtLeast(4, 11) }

    enum Offset {

        static let unknown = 2
        static let firmware = 4
        static let firmwareParts = 4
        static let protocolVersion = 8
    }

    public static func decode(_ frame: ApexResponseFrame) -> ApexVersion? {
        if frame.objectType != ApexProtocol.ReadOpcode.version { return nil }
        if !frame.has(Offset.protocolVersion, 2) { return nil }
        return ApexVersion(
            // The parts stand in the order the pump shows them; a part of zero before the first other one is no part.
            firmware: Array((0..<Offset.firmwareParts).map { frame.byteAt(Offset.firmware + $0) }.drop(while: { $0 == 0 })),
            protocolMajor: frame.byteAt(Offset.protocolVersion),
            protocolMinor: frame.byteAt(Offset.protocolVersion + 1),
            unknown: (0..<Offset.firmware - Offset.unknown).map { frame.byteAt(Offset.unknown + $0) }
        )
    }
}
