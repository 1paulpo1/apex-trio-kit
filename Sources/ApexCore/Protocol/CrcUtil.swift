/// CRC-16/Modbus, which every frame in both directions carries, little endian, at its end.
public enum CrcUtil {

    private static let polynomial = 0xA001
    private static let initial = 0xFFFF

    /// The CRC of the first `length` bytes of `data`; of all of it when `length` is nil.
    public static func crc16Modbus(_ data: [UInt8], length: Int? = nil) -> Int {
        var crc = initial
        for index in 0..<(length ?? data.count) {
            crc ^= Int(data[index])
            for _ in 0..<8 {
                crc = crc & 1 != 0 ? (crc >> 1) ^ polynomial : crc >> 1
            }
        }
        return crc & 0xFFFF
    }

    /// The CRC as the two bytes appended to a frame.
    public static func crc16ModbusLeBytes(_ data: [UInt8], length: Int? = nil) -> [UInt8] {
        let crc = crc16Modbus(data, length: length)
        return [UInt8(crc & 0xFF), UInt8((crc >> 8) & 0xFF)]
    }

    /// Whether a frame's last two bytes are the CRC of everything before them.
    public static func isFrameValid(_ frame: [UInt8]) -> Bool {
        if frame.count < 3 { return false }
        let expected = Int(frame[frame.count - 2]) | (Int(frame[frame.count - 1]) << 8)
        return crc16Modbus(frame, length: frame.count - 2) == expected
    }
}
