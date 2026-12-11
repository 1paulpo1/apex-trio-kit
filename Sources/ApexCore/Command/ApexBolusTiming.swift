/// How long the delivery waits for the pump's first progress frame, and how often it polls while
/// the bolus runs. Production values are the pump's; tests inject short ones so a silence scenario
/// runs instantly on `TestTime`.
public struct ApexBolusTiming: Equatable {

    public var firstProgressWaitMs: Int
    public var pollMs: Int

    public init(firstProgressWaitMs: Int = 5_000, pollMs: Int = 500) {
        self.firstProgressWaitMs = firstProgressWaitMs
        self.pollMs = pollMs
    }

    public static let `default` = ApexBolusTiming()
}
