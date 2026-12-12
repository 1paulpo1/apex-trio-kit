import XCTest
@testable import ApexCore

final class ApexExchangeTimingTests: XCTestCase {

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
