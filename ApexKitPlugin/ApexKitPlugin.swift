import ApexKit
import Foundation
import LoopKitUI

public final class ApexKitPlugin: NSObject, PumpManagerUIPlugin {
    public var pumpManagerType: PumpManagerUI.Type? { ApexPumpManager.self }
    public var cgmManagerType: CGMManagerUI.Type? { nil }

    public override init() {
        super.init()
    }
}
