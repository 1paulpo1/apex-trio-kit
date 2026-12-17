import ApexBluetooth
import ApexCore
import LoopKit
import LoopKitUI
import SwiftUI
import UIKit

/// The screens of the Apex pump, as the app asks for them.
extension ApexPumpManager: PumpManagerUI {

    public static func setupViewController(
        initialSettings settings: PumpManagerSetupSettings, bluetoothProvider: BluetoothProvider, colorPalette: LoopUIColorPalette,
        allowDebugFeatures: Bool, prefersToSkipUserInteraction: Bool, allowedInsulinTypes: [InsulinType]
    ) -> SetupUIResult<PumpManagerViewController, PumpManagerUI> {
        .userInteractionRequired(ApexUICoordinator(pumpManager: nil, setup: settings, insulinTypes: allowedInsulinTypes))
    }

    public func settingsViewController(
        bluetoothProvider: BluetoothProvider, colorPalette: LoopUIColorPalette, allowDebugFeatures: Bool, allowedInsulinTypes: [InsulinType]
    ) -> PumpManagerViewController {
        ApexUICoordinator(pumpManager: self, setup: nil, insulinTypes: allowedInsulinTypes)
    }

    public func deliveryUncertaintyRecoveryViewController(
        colorPalette: LoopUIColorPalette, allowDebugFeatures: Bool
    ) -> (UIViewController & CompletionNotifying) {
        ApexUncertaintyCoordinator(pumpManager: self)
    }

    public func hudProvider(
        bluetoothProvider: BluetoothProvider, colorPalette: LoopUIColorPalette, allowedInsulinTypes: [InsulinType]
    ) -> HUDProvider? {
        nil
    }

    public static func createHUDView(rawValue: [String: Any]) -> BaseHUDView? { nil }

    public static var onboardingImage: UIImage? { pumpImage }

    public var smallImage: UIImage? { Self.pumpImage }

    /// The product photo lives in `ApexKitUI/Assets.xcassets`, which the ApexKit target compiles into
    /// the framework bundle. `Bundle(for:)` finds it there.
    private static var pumpImage: UIImage? {
        UIImage(named: "apex-pump", in: Bundle(for: ApexPumpManager.self), compatibleWith: nil)
    }

    public var pumpStatusHighlight: PumpStatusHighlight? {
        let pump = driver.pumpState
        if settings.state.accountOpen {
            return PumpStatusHighlight(localizedMessage: String(localized: "Account not settled", comment: "Apex pump status highlight when the bolus account is not settled"), imageName: "exclamationmark.circle.fill", state: .critical)
        }
        if !pump.activeAlarmCodes.isEmpty {
            return PumpStatusHighlight(localizedMessage: String(localized: "Pump alarm", comment: "Apex pump status highlight while a pump alarm is active"), imageName: "exclamationmark.circle.fill", state: .critical)
        }
        if settings.state.setupPending {
            return PumpStatusHighlight(localizedMessage: String(localized: "Pump setup incomplete", comment: "Apex pump status highlight while the mandatory onboarding setup step is still pending"), imageName: "exclamationmark.triangle.fill", state: .critical)
        }
        if pump.unsupported {
            return PumpStatusHighlight(localizedMessage: String(localized: "Pump not supported", comment: "Apex pump status highlight when the pump protocol is not supported"), imageName: "exclamationmark.circle.fill", state: .critical)
        }
        if let lastSync, Date().timeIntervalSince(lastSync) > Self.signalLossSeconds {
            return PumpStatusHighlight(localizedMessage: String(localized: "Signal loss", comment: "Apex pump status highlight when the pump has not been heard from for a long time"), imageName: "exclamationmark.circle.fill", state: .critical)
        }
        if pumpDataIsStale {
            return PumpStatusHighlight(localizedMessage: String(localized: "No pump data", comment: "Apex pump status highlight when no fresh pump data is arriving"), imageName: "exclamationmark.triangle.fill", state: .warning)
        }
        if pump.suspended {
            return PumpStatusHighlight(localizedMessage: String(localized: "Pump stopped", comment: "Apex pump status highlight while delivery is suspended"), imageName: "pause.circle.fill", state: .warning)
        }
        return nil
    }

    public var pumpLifecycleProgress: DeviceLifecycleProgress? { nil }

    public var pumpStatusBadge: DeviceStatusBadge? { nil }

    /// With no answer of the pump for this long the app shows the signal as lost: two of the longest heartbeat periods.
    private static let signalLossSeconds = 12.0 * 60.0

    /// The heartbeat is late enough for the watchdog. The pump may still answer a status read, so this is
    /// separate from the signal-loss highlight: no heartbeat means no fresh pump data for the loop.
    /// The one stale definition, shared by the highlight above and the pump screen's connection text.
    var pumpDataIsStale: Bool {
        guard driver.pumpState.isInitialized else { return false }
        return driver.heartbeatOverdue.isLate(nowMs: driver.time.nowMs())
    }
}

/// The navigation of the Apex screens: the onboarding for a new pump, the pump screen for a paired one.
final class ApexUICoordinator: UINavigationController, PumpManagerOnboarding, CompletionNotifying {

    weak var pumpManagerOnboardingDelegate: PumpManagerOnboardingDelegate?
    weak var completionDelegate: CompletionDelegate?

    private let pumpManager: ApexPumpManager
    private let insulinTypes: [InsulinType]
    /// The app already has the manager: a pump paired in this flow, or the recovered setup step of
    /// a pump it knows. Only then does a cancel have to tell the app the pump is being removed.
    private var pumpCreated: Bool

    init(pumpManager: ApexPumpManager?, setup: PumpManagerSetupSettings?, insulinTypes: [InsulinType]) {
        let manager: ApexPumpManager
        if let pumpManager {
            manager = pumpManager
        } else {
            var state = ApexManagerState()
            state.maxBolusUnits = setup?.maxBolusUnits ?? 0.0
            state.maxBasalRate = setup?.maxBasalRateUnitsPerHour ?? 0.0
            manager = ApexPumpManager(state: state)
        }
        self.pumpManager = manager
        self.pumpCreated = manager.isOnboarded
        self.insulinTypes = insulinTypes
        super.init(navigationBarClass: UINavigationBar.self, toolbarClass: UIToolbar.self)
    }

    @available(*, unavailable) required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        guard viewControllers.isEmpty else { return }
        // Both screens carry their own navigation bar: the pump screen and the onboarding are
        // SwiftUI NavigationStacks.
        setNavigationBarHidden(true, animated: false)
        setViewControllers([startingScreen()], animated: false)
    }

    /// A paired pump with its setup done opens the pump screen; a paired pump still flagged for the
    /// mandatory setup opens onboarding at the setup step; a new pump starts at the introduction.
    private func startingScreen() -> UIViewController {
        if pumpManager.isOnboarded && !pumpManager.settings.state.setupPending {
            return pumpScreen()
        }
        return onboardingScreen()
    }

    private func onboardingScreen() -> UIViewController {
        let model = ApexOnboardingModel(
            pumpManager: pumpManager,
            insulinTypes: insulinTypes,
            startAtSetup: pumpManager.isOnboarded && pumpManager.settings.state.setupPending,
            events: ApexOnboardingModel.Events(
                didCreate: { [weak self] manager in
                    guard let self else { return }
                    pumpCreated = true
                    pumpManagerOnboardingDelegate?.pumpManagerOnboarding(didCreatePumpManager: manager)
                },
                didFinish: { [weak self] manager in
                    guard let self else { return }
                    pumpManagerOnboardingDelegate?.pumpManagerOnboarding(didOnboardPumpManager: manager)
                    completionDelegate?.completionNotifyingDidComplete(self)
                },
                didCancel: { [weak self] manager in
                    guard let self else { return }
                    // Before a pair there is nothing the app holds, so the sheet just closes; a
                    // pump it knows is announced as gone first.
                    guard pumpCreated else {
                        close()
                        return
                    }
                    manager.notifyDelegateOfDeactivation { [weak self] in
                        DispatchQueue.main.async { self?.close() }
                    }
                }
            )
        )
        // The model's cancel runs the rollback and reports it through `didCancel`, which closes
        // the sheet above.
        let screen = UIHostingController(rootView: ApexOnboardingView(model: model, cancel: { model.cancel() }))
        screen.title = "Apex TruCare III"
        return screen
    }

    private func pumpScreen() -> UIViewController {
        let model = ApexPumpScreenModel(pumpManager)
        let view = ApexPumpScreen(
            model: model, done: { [weak self] in self?.close() },
            remove: { [weak self] in
                guard let self else { return }
                pumpManager.forgetPump()
                pumpManager.notifyDelegateOfDeactivation { DispatchQueue.main.async { self.close() } }
            }
        )
        let screen = UIHostingController(rootView: NavigationStack { view })
        screen.title = "Apex TruCare III"
        setNavigationBarHidden(true, animated: false)
        return screen
    }

    private func close() {
        completionDelegate?.completionNotifyingDidComplete(self)
    }
}
