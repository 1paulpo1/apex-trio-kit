import XCTest
@testable import ApexCore

/// An exchange a test drives: it answers commands from `answer` and can run `onSend` while the
/// caller is still inside `sendControlAndWait`, the way a progress frame can arrive.
final class ScriptedCommandPort: ApexCommandPort {

    var linked = true
    var answer: ApexAnswer = .none
    var onSend: (() -> Void)?
    var answerForOpcode: ((UInt8) -> ApexAnswer)?
    var onSendOpcode: ((UInt8) -> Void)?
    private(set) var commands: [(opcode: UInt8, payload: [UInt8], group: UInt8)] = []

    func sendControlAndWait(_ opcode: UInt8, payload: [UInt8], group: UInt8) -> ApexAnswer {
        commands.append((opcode, payload, group))
        onSend?()
        onSendOpcode?(opcode)
        return answerForOpcode?(opcode) ?? answer
    }

    func noteUnaskedFrame() {}
}
