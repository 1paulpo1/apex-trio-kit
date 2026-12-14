import XCTest
@testable import ApexCore

final class ApexExchangeTimingTests: XCTestCase {

    /// One bench over shared log/preferences/trace instances, so `deepLines` and
    /// `deepLogging` are the very ones the exchange and its trace see. (The timeout test
    /// below uses separate pairs, which would disconnect them.)
    private func deepBench() -> (log: CollectingLog, preferences: TestPreferences, link: TestLink, exchange: ApexExchange) {
        let log = CollectingLog()
        let preferences = TestPreferences()
        let time = TestTime()
        let link = TestLink()
        let trace = ApexTrace(log, preferences, time)
        let exchange = ApexExchange(
            log, preferences, link, trace, CollectingNotifier(), time, commandTimeoutMs: 50
        )
        link.replies = [hexToBytes(Frames.ack)]
        return (log, preferences, link, exchange)
    }

    private func seq(_ line: String) throws -> Int {
        try XCTUnwrap(Int(line.split(separator: "|", omittingEmptySubsequences: false)[3]))
    }

    func testDeepLoggingOffEmitsNothing() {
        let (log, _, _, exchange) = deepBench()
        _ = exchange.sendControlAndWait(ApexProtocol.ControlOpcode.bolus, payload: [0x28, 0x00])
        XCTAssertTrue(log.deepLines.isEmpty)
    }

    func testDeepLoggingCapturesVerbatimTxAndRxInOrder() throws {
        let (log, preferences, link, exchange) = deepBench()
        preferences.deepLogging = true
        let answer = exchange.sendControlAndWait(ApexProtocol.ControlOpcode.bolus, payload: [0x28, 0x00])
        XCTAssertEqual(answer, .accepted)
        XCTAssertEqual(log.deepLines.count, 2)
        XCTAssertEqual(link.writes.count, 1)
        guard log.deepLines.count == 2, link.writes.count == 1 else { return }
        // TX line decodes to exactly the written bytes, identity block included.
        XCTAssertEqual(hexToBytes(String(log.deepLines[0].split(separator: "|").last!)), link.writes[0])
        XCTAssertEqual(Array(link.writes[0][6..<18]).map { String($0, radix: 16) }, Array("APEX12345678".utf8).map { String($0, radix: 16) })
        // RX line decodes to the ack chunk as delivered.
        XCTAssertEqual(hexToBytes(String(log.deepLines[1].split(separator: "|").last!)), hexToBytes(Frames.ack))
        // Ordering vs EXCH done: shared seq counter — TX seq < RX seq < done seq.
        let done = try XCTUnwrap(log.lines.first { $0.contains("EXCH|done") })
        XCTAssertLessThan(try seq(log.deepLines[0]), try seq(log.deepLines[1]))
        XCTAssertLessThan(try seq(log.deepLines[1]), try seq(done))
    }

    func testDeepLoggingCapturesACrcBrokenReplyChunk() throws {
        let (log, preferences, link, exchange) = deepBench()
        preferences.deepLogging = true
        var broken = hexToBytes(Frames.ack)
        broken[broken.count - 1] ^= 0xFF // corrupt CRC only (never the length byte)
        link.replies = [broken]
        let answer = exchange.sendControlAndWait(ApexProtocol.ControlOpcode.bolus, payload: [0x28, 0x00])
        XCTAssertEqual(answer, .none)
        XCTAssertEqual(log.deepLines.count, 2)
        guard log.deepLines.count == 2 else { return }
        XCTAssertEqual(hexToBytes(String(log.deepLines[1].split(separator: "|").last!)), broken)
        let done = try XCTUnwrap(log.lines.first { $0.contains("EXCH|done") })
        XCTAssertLessThan(try seq(log.deepLines[1]), try seq(done))
    }

    func testDeepLoggingIsIndependentOfTraceEnabled() {
        let (log, preferences, _, exchange) = deepBench()
        preferences.traceEnabled = false
        preferences.deepLogging = true
        _ = exchange.sendControlAndWait(ApexProtocol.ControlOpcode.bolus, payload: [0x28, 0x00])
        XCTAssertEqual(log.deepLines.count, 2)
        XCTAssertTrue(log.tracedEvents().isEmpty)
    }

    func testACommandWithNoAnswerReturnsNoneAfterTheInjectedTimeout() {
        let time = TestTime()
        let link = TestLink()
        link.acceptsWrite = true
        link.replies = [] // the write succeeds, the pump never answers
        let started = Date()
        let exchange = ApexExchange(
            CollectingLog(), TestPreferences(), link, ApexTrace(CollectingLog(), TestPreferences(), time),
            CollectingNotifier(), time, commandTimeoutMs: 50
        )
        let answer = exchange.sendControlAndWait(ApexProtocol.ControlOpcode.bolus, payload: [0x01, 0x00])
        XCTAssertEqual(answer, .none)
        let wall = Date().timeIntervalSince(started)
        XCTAssertLessThan(wall, 1.0, "the test must not wait the production nine seconds")
    }
}
