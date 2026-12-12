/// What `ApexBolusDelivery` needs from the exchange: one control command at a time, the link state,
/// and the note that a frame came unasked. A seam so the delivery state machine can be tested
/// without Bluetooth; `ApexExchange` is the only production implementation.
public protocol ApexCommandPort: AnyObject {

    /// True while the link to the pump is up.
    var linked: Bool { get }

    /// Send a control command and wait for the pump to accept or refuse it.
    func sendControlAndWait(_ opcode: UInt8, payload: [UInt8], group: UInt8) -> ApexAnswer

    /// A frame came that answers no request of ours.
    func noteUnaskedFrame()
}
