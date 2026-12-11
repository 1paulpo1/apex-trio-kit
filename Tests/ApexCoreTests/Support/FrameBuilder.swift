import XCTest
@testable import ApexCore

/// A pump frame with a real CRC. `length` defaults to the total byte count, the way every
/// non-0xA5 frame in the fixtures declares it.
func pumpFrame(
    length: UInt8? = nil,
    frameId: UInt8 = 0xA3,
    object: UInt8,
    count: UInt8 = 0,
    index: UInt8 = 0,
    payload: [UInt8] = []
) -> [UInt8] {
    precondition(payload.count <= 247)
    let declared = length ?? UInt8(6 + payload.count + 2)
    let body = [ApexResponseFrame.marker, declared, count, frameId, object, index] + payload
    return body + CrcUtil.crc16ModbusLeBytes(body)
}

/// Feed one frame through the parser the driver uses, and fail if it does not come back whole.
func parsedFrame(
    _ raw: [UInt8],
    file: StaticString = #filePath,
    line: UInt = #line
) -> ApexResponseFrame {
    let frames = ApexResponseParser().feed(raw)
    XCTAssertEqual(frames.count, 1, "parser did not return exactly one frame", file: file, line: line)
    XCTAssertEqual(frames.first?.raw, raw, "parser changed the frame bytes", file: file, line: line)
    return frames.first ?? ApexResponseFrame(raw)
}
