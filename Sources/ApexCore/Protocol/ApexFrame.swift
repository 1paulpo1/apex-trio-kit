import Foundation

public enum ApexFrameError: Error, Equatable {

    /// The serial number is not exactly `ApexFrame.serialLength` digits.
    case badSerial

    /// The identity block is not `ApexFrame.identityLength` bytes.
    case badIdentity(size: Int)
}

/// Builds the request frames sent to the pump.
public enum ApexFrame {

    /// The parameter of a request that takes none.
    public static let noParameter: UInt8 = 0xAA

    /// The bytes of a frame as the logs show them: two hex digits each, a space between.
    public static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { byte -> String in
            let digits = String(byte, radix: 16)
            return digits.count < 2 ? "0" + digits : digits
        }.joined(separator: " ")
    }

    public static let identityPrefix = String(decoding: [0x41, 0x50, 0x45, 0x58] as [UInt8], as: UTF8.self)

    /// Digits in a pump serial number.
    public static let serialLength = 8

    public static let identityLength = identityPrefix.utf8.count + serialLength

    public static let headerLength = 6 + identityLength

    public static let crcLength = 2

    /// Whether `serialNumber` can address a pump at all: the pump refuses a request whose serial is wrong by a digit.
    public static func isValidSerial(_ serialNumber: String) -> Bool {
        let serial = Array(serialNumber.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        return serial.count == serialLength && serial.allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
    }

    /// The identity block every request carries, built from the pump's serial number.
    ///
    /// - Throws: `ApexFrameError.badSerial` if the serial is not exactly `serialLength` digits.
    public static func identityOf(_ serialNumber: String) throws -> [UInt8] {
        let serial = serialNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidSerial(serial) else { throw ApexFrameError.badSerial }
        return Array((identityPrefix + serial).utf8)
    }

    /// A complete request frame.
    ///
    /// - Parameters:
    ///   - identity: see `identityOf`
    ///   - parameter: `noParameter` unless the opcode takes one
    /// - Throws: `ApexFrameError.badIdentity` if the identity is not `identityLength` bytes.
    public static func buildRequest(
        group: UInt8,
        mode: UInt8,
        opcode: UInt8,
        identity: [UInt8],
        parameter: UInt8 = noParameter,
        payload: [UInt8] = []
    ) throws -> [UInt8] {
        guard identity.count == identityLength else { throw ApexFrameError.badIdentity(size: identity.count) }
        let totalLength = headerLength + payload.count + crcLength
        var frame = [UInt8](repeating: 0, count: totalLength)
        frame[0] = group
        frame[1] = UInt8(totalLength & 0xFF)
        frame[2] = UInt8((totalLength >> 8) & 0xFF)
        frame[3] = mode
        frame[4] = opcode
        frame[5] = parameter
        for (index, byte) in identity.enumerated() { frame[6 + index] = byte }
        for (index, byte) in payload.enumerated() { frame[headerLength + index] = byte }
        let crc = CrcUtil.crc16ModbusLeBytes(frame, length: totalLength - crcLength)
        frame[totalLength - 2] = crc[0]
        frame[totalLength - 1] = crc[1]
        return frame
    }
}
