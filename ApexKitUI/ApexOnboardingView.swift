import ApexBluetooth
import ApexCore
import Foundation
import LoopKit
import SwiftUI

/// Onboarding a pump, in three screens: an introduction, pairing (the pump is found before the
/// password is asked, then connected), and the mandatory setup step. One `NavigationStack` over the
/// model's step, so the system back button walks the flow back and Cancel is available on every
/// step. The model owns the steps, the search and the setup write; this view only lays them out.
struct ApexOnboardingView: View {

    @ObservedObject var model: ApexOnboardingModel
    /// The coordinator's cancel action: it runs the model's rollback, which ends in the
    /// coordinator's deactivation and completion, and with it the close of the sheet.
    let cancel: () -> Void

    @State private var askCancel = false
    @State private var askSetPump = false
    @State private var showPassword = false

    /// The screens the stack pushes over the introduction, which is its root.
    private enum Screen: Hashable {
        case pairing, setup
    }

    private let introLines: [String] = [
        String(localized: "Turn on the pump's Bluetooth and its pairing mode.", comment: "Apex introduction guidance: turn the pump's Bluetooth and pairing mode on"),
        String(localized: "Keep the pump nearby and its screen awake.", comment: "Apex introduction guidance: keep the pump close with its screen awake"),
        String(localized: "Keep the pump's serial number and Bluetooth password at hand.", comment: "Apex introduction guidance: have the pump serial and password ready")
    ]

    /// The stack's path, derived from the model's step: it is the one state machine, so a forward
    /// transition pushes and a back pop asks the model to move one step back. The recovered start
    /// has no pairing inputs to go back to, so setup is the root with no pairing screen under it.
    private var path: Binding<[Screen]> {
        Binding(
            get: {
                switch model.step {
                case .intro: return []
                case .pairing: return [.pairing]
                case .setup: return model.recovered ? [.setup] : [.pairing, .setup]
                }
            },
            set: { newPath in
                // Only pops arrive here; forward pushes follow the model's step. On the recovered
                // start setup is the root: a pop attempt never moves the step, and the binding's
                // value puts setup straight back.
                guard !(model.step == .setup && model.recovered) else { return }
                switch (model.step, newPath.last) {
                case (.setup, .pairing):
                    model.back()
                case (.setup, nil):
                    model.back()
                    model.back()
                case (.pairing, nil):
                    model.back()
                default:
                    break
                }
            }
        )
    }

    var body: some View {
        NavigationStack(path: path) {
            introScreen
                .navigationDestination(for: Screen.self) { screen in
                    switch screen {
                    case .pairing: pairingScreen
                    case .setup: setupScreen
                    }
                }
        }
        .alert(
            String(localized: "Cancel onboarding?", comment: "Apex onboarding alert title before cancelling onboarding"),
            isPresented: $askCancel
        ) {
            Button(String(localized: "Cancel onboarding", comment: "Apex onboarding alert button that cancels onboarding and rolls back"), role: .destructive) {
                cancel()
            }
            Button(String(localized: "Keep onboarding", comment: "Apex onboarding alert button that stays in onboarding"), role: .cancel) {}
        } message: {
            Text(String(
                localized: "Onboarding will be cancelled and all changes rolled back. A pump that was paired will be forgotten and will keep delivering its current schedule.",
                comment: "Apex onboarding alert message explaining that cancelling rolls everything back"
            ))
        }
        // A swipe that closes the sheet skips `cancel()`, so a paired pump would stay behind,
        // pending setup: the hosted sheet may only close through Cancel (which rolls back) or
        // Set pump. The UIKit half reaches the modal the coordinator is presented in; the SwiftUI
        // modifier covers a host that puts this view in a SwiftUI sheet.
        .interactiveDismissDisabled()
        .background(ModalDismissBlocker())
        .animation(.easeInOut, value: model.step)
        .onChange(of: model.search) { _, newSearch in
            if case .found = newSearch { successHaptic() }
        }
        .onChange(of: model.step) { _, newStep in
            if newStep == .setup { successHaptic() }
        }
        .onChange(of: model.pairingError) { _, error in
            if error != nil { errorHaptic() }
        }
        .onChange(of: model.setupError) { _, error in
            if error != nil { errorHaptic() }
        }
        .onDisappear { model.stop() }
    }

    private func successHaptic() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private func errorHaptic() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }

    /// The one primary action of a screen, shown in the floating bottom bar so every step offers
    /// its next action in the same place, above the keyboard's accessory area.
    private func primaryCTA<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 8) {
            content()
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
    }

    // MARK: Introduction

    private var introScreen: some View {
        Form {
            Section {
                if let image = UIImage(named: "apex-pump", in: Bundle(for: ApexPumpManager.self), compatibleWith: nil) {
                    HStack {
                        Spacer()
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(height: 120)
                            .accessibilityHidden(true)
                        Spacer()
                    }
                }
            }
            .listRowBackground(Color.clear)
            
            Section(header: Text(String(localized: "Before you start", comment: "Apex introduction section header for the preparation guidance"))) {
                ForEach(introLines, id: \.self) { line in
                    Label(line, systemImage: "checkmark.circle")
                }
            }
            Section {
            } footer: {
                Text(String(
                    localized: "This driver is for bench tests only. It is not tested for use on a person.",
                    comment: "Apex onboarding bench-test disclaimer"
                ))
            }
        }
        .navigationTitle(String(localized: "Welcome!", comment: "Apex onboarding welcome navigation title"))
        .toolbar { cancelToolbar }
        .floatingSafeAreaBar {
            primaryCTA {
                Button {
                    withAnimation { model.continueToPairing() }
                } label: {
                    Text(String(localized: "Continue", comment: "Apex introduction button that moves to the pairing step"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
    }

    // MARK: Pairing

    @FocusState private var focus: Field?
    private enum Field { case serial, password }

    /// Whether the pairing screen's status section has something to say: the progress label
    /// while an action runs, or the hint that explains why the primary action is disabled.
    private var showsPairingStatus: Bool {
        model.busy || model.findHint != nil
    }

    private var pairingScreen: some View {
        Form {
            Section {
                if let image = UIImage(named: "apex-pump-status", in: Bundle(for: ApexPumpManager.self), compatibleWith: nil) {
                    HStack {
                        Spacer()
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(height: 170)
                            .accessibilityLabel(String(
                                localized: "Example pump status screen showing S/N 12345678 and B/P 987654.",
                                comment: "Apex pairing accessibility label for the example status screen image"
                            ))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        Spacer()
                    }
                }
            }
            .listRowBackground(Color.clear)
            
            Section(
                header: Text(String(localized: "Connect you pump", comment: "Apex pairing section header for the pump serial")),
                footer: Text(String(
                    localized: "The serial number (S/N) and Bluetooth password (B/P) are shown on the pump's status screen, like in this example.",
                    comment: "Apex pairing guidance pointing at the example status screen showing the serial and password"
                ))
            ) {
                TextField(
                    String(localized: "Serial number", comment: "Apex pairing serial number field label"),
                    text: $model.serial
                )
                .keyboardType(.numberPad)
                .focused($focus, equals: .serial)
                .disabled(model.busy || model.foundAddress != nil)
                .privacySensitive()
                if let address = model.foundAddress {
                    LabeledContent(String(localized: "Found pump", comment: "Apex pairing row label naming the pump the search found")) {
                        Text(model.foundPumpName ?? "")
                            .monospacedDigit()
                    }
                    secondaryCaption(address)
                    Button(String(localized: "Search again", comment: "Apex pairing button that clears the found pump so another serial can be tried")) {
                        model.searchAgain()
                    }
                    .disabled(model.busy)
                }
            }

            if showsPairingStatus {
                Section {
                    if model.busy {
                        progressRow
                    } else if let hint = model.findHint {
                        secondaryCaption(hint)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if model.foundAddress != nil {
                passwordSection
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeInOut, value: model.foundAddress != nil)
        .animation(.easeInOut, value: showsPairingStatus)
        .scrollDismissesKeyboard(.interactively)
        // A revealed password is not carried back into the pairing screen from setup.
        .onDisappear { showPassword = false }
        .navigationTitle(String(localized: "Pairing", comment: "Apex pairing screen title"))
        .toolbar {
            cancelToolbar
        }
        .floatingSafeAreaBar {
            pairingCTA
        }
        .alert(
            String(localized: "Could not pair the pump", comment: "Apex pairing alert title when the search or connection failed"),
            isPresented: Binding(
                get: { model.pairingError != nil },
                set: { if !$0 { model.clearPairingError() } }
            )
        ) {
            Button(String(localized: "OK", comment: "Apex pairing alert dismiss button"), role: .cancel) {
                model.clearPairingError()
            }
        } message: {
            Text(model.pairingError ?? "")
        }
    }

    private var passwordSection: some View {
        Group {
            Section(
                header: Text(String(localized: "Bluetooth password", comment: "Apex pairing section header for the Bluetooth password")),
                footer: Text(String(
                    localized: "If the pump has a Bluetooth password, type it. If it has none, turn on 'This pump has no Bluetooth password' below.",
                    comment: "Apex pairing guidance on the Bluetooth password"
                ))
            ) {
                HStack {
                    Group {
                        if showPassword {
                            TextField(
                                String(localized: "Bluetooth password", comment: "Apex pairing Bluetooth password field label"),
                                text: $model.password
                            )
                            .focused($focus, equals: .password)
                        } else {
                            SecureField(
                                String(localized: "Bluetooth password", comment: "Apex pairing Bluetooth password field label"),
                                text: $model.password
                            )
                            .focused($focus, equals: .password)
                        }
                    }
                    .keyboardType(.numberPad)
                    .disabled(model.busy || model.acknowledgeNoPassword)
                    .privacySensitive()
                    Button {
                        showPassword.toggle()
                    } label: {
                        Image(systemName: showPassword ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.busy || model.acknowledgeNoPassword)
                    .accessibilityLabel(showPassword
                        ? String(localized: "Hide Bluetooth password", comment: "Apex pairing button that hides the Bluetooth password")
                        : String(localized: "Show Bluetooth password", comment: "Apex pairing button that reveals the Bluetooth password"))
                }
                Toggle(
                    String(localized: "This pump has no Bluetooth password", comment: "Apex pairing toggle confirming the pump has no Bluetooth password"),
                    isOn: Binding(
                        get: { model.acknowledgeNoPassword },
                        set: { model.setNoPassword($0) }
                    )
                )
                .disabled(model.busy)
                if model.acknowledgeNoPassword {
                    Text(String(
                        localized: "This pump will have no Bluetooth password protection. Anyone nearby who knows the serial can connect.",
                        comment: "Apex pairing warning when the pump has no Bluetooth password"
                    ))
                }
            }
        }
    }

    /// The pairing screen's primary action, in the floating bottom bar like every other step's:
    /// Search until the pump is found, Connect afterwards. The reason the action is still
    /// disabled sits in the pairing status section above it.
    private var pairingCTA: some View {
        primaryCTA {
            if model.foundAddress != nil {
                Button {
                    withAnimation { model.connect() }
                } label: {
                    Text(String(localized: "Connect", comment: "Apex pairing button that connects to the found pump"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!model.canConnect)
            } else {
                Button {
                    withAnimation { model.searchForPump() }
                } label: {
                    Text(String(localized: "Search", comment: "Apex pairing button that looks for the pump"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!model.canSearch)
            }
        }
    }

    // MARK: Setup

    private var setupScreen: some View {
        Form {
            if !model.insulinTypes.isEmpty {
                Section(
                    header: Label(String(localized: "Insulin you are using", comment: "Apex setup section header for the insulin type"), systemImage: "1.circle.fill"),
                    footer: Text(String(
                        localized: "Be carefull, you are cannot change it after setup is complete",
                        comment: "Apex setup footer explaining the insulin type cannot be changed"
                    ))
                ) {
                    Picker(
                        String(localized: "Insulin type", comment: "Apex setup insulin type picker label"),
                        selection: $model.insulin
                    ) {
                        ForEach(model.insulinTypes, id: \.rawValue) { type in
                            Text(type.brandName).tag(Optional(type))
                        }
                    }
                    .disabled(model.busy)
                }
            }
            Section(
                header: Label(String(localized: "Driver's heartbeat", comment: "Apex setup section header for the heartbeat period"), systemImage: "2.circle.fill"),
                footer: Text(String(
                    localized: "The pump tells the driver it is there once a period. A short period keeps the app's data fresh and uses more of the pump's battery.",
                    comment: "Apex setup footer explaining the heartbeat period trade-off"
                ))
            ) {
                Picker(
                    String(localized: "Heartbeat period", comment: "Apex setup heartbeat period picker label"),
                    selection: $model.heartbeat
                ) {
                    ForEach(ApexConst.heartbeatPeriods, id: \.self) { minutes in
                        Text(String(localized: "\(minutes) min", comment: "Apex setup heartbeat period picker row, minutes"))
                            .tag(minutes)
                    }
                }
                .disabled(model.busy)
            }
        }
        .floatingSafeAreaBar {
            primaryCTA {
                if model.busy {
                    progressRow
                }
                Button {
                    askSetPump = true
                } label: {
                    Text(String(localized: "Set pump", comment: "Apex setup button that writes the pump's baseline and completes onboarding"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!model.canSetPump)
                .alert(
                    String(localized: "Set up the pump for the app?", comment: "Apex setup confirmation title before writing the pump's baseline"),
                    isPresented: $askSetPump
                ) {
                    Button(String(localized: "Set up", comment: "Apex setup confirmation button that writes the pump's baseline")) {
                        withAnimation { model.setPump() }
                    }
                    Button(String(localized: "Cancel", comment: "Apex setup confirmation alert cancel button"), role: .cancel) {}
                } message: {
                    Text(setupWarning)
                }
            }
        }
        .navigationTitle(String(localized: "Setup", comment: "Apex setup screen title"))
        // The recovered start has no pairing inputs to go back to, and while Set pump runs the
        // write owns the screen: no Back there either.
        .navigationBarBackButtonHidden(model.recovered || model.busy)
        .toolbar { cancelToolbar }
        .alert(
            String(localized: "The pump was not set up", comment: "Apex setup alert title after a failed Set pump"),
            isPresented: Binding(
                get: { model.setupError != nil },
                set: { if !$0 { model.clearSetupError() } }
            )
        ) {
            Button(String(localized: "Retry", comment: "Apex setup alert button that runs Set pump again")) {
                model.retry()
            }
            Button(String(localized: "OK", comment: "Apex setup alert dismiss button"), role: .cancel) {
                model.clearSetupError()
            }
        } message: {
            Text(model.setupError ?? "")
        }
    }

    private var setupWarning: String {
        String(
            localized: "This writes extended boluses off, brightness 10%, vibration alarms, and screen off after 15 s. It can overwrite your Display and Notifications choices.",
            comment: "Apex setup warning that writing the baseline overwrites pump settings"
        )
    }

    // MARK: Shared pieces

    @ToolbarContentBuilder
    private var cancelToolbar: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            Button(String(localized: "Cancel", comment: "Apex onboarding toolbar cancel button")) {
                askCancel = true
            }
            // While Set pump runs the write owns the pump: cancelling would forget a pump still
            // being reconfigured. A search or a pair in flight cancels safely.
            .disabled(!model.canCancel)
        }
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button(action: { focus = nil }, label: {
                Image(systemName: "keyboard.chevron.compact.down")
            })
        }
    }

    private var progressRow: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .accessibilityHidden(true)
            Text(model.message.isEmpty
                ? String(localized: "Working…", comment: "Apex onboarding progress fallback when the model has no message")
                : model.message)
        }
        .accessibilityElement(children: .combine)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The secondary caption style shared by the pairing hint and the found pump's advertisement
    /// address.
    private func secondaryCaption(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
    }
}

/// Keeps the modal that hosts onboarding from being swiped away. The coordinator is presented
/// by the app in a UIKit modal, where SwiftUI's `interactiveDismissDisabled` cannot reach the
/// presentation controller; this sets `isModalInPresentation` on the top-most controller of the
/// hosted hierarchy (the sheet's own container) instead, and clears it when the view goes away.
private struct ModalDismissBlocker: UIViewControllerRepresentable {

    func makeUIViewController(context: Context) -> UIViewController {
        Controller()
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        (controller as? Controller)?.block()
    }

    static func dismantleUIViewController(_ controller: UIViewController, coordinator: ()) {
        (controller as? Controller)?.unblock()
    }

    final class Controller: UIViewController {
        private weak var blocked: UIViewController?

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            block()
        }

        func block() {
            guard let top = topMost else { return }
            top.isModalInPresentation = true
            blocked = top
        }

        func unblock() {
            blocked?.isModalInPresentation = false
            blocked = nil
        }

        private var topMost: UIViewController? {
            var top: UIViewController = self
            while let parent = top.parent { top = parent }
            return top == self ? nil : top
        }
    }
}

/// A bottom bar that floats over the scrolling content: the system's own safe area bar on
/// iOS 26 and later, and a safe area inset with the bar material before it.
private struct FloatingSafeAreaBarModifier<InsetContent: View>: ViewModifier {
    let insetContent: () -> InsetContent

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .safeAreaBar(edge: .bottom) {
                    insetContent()
                }
        } else {
            content.safeAreaInset(edge: .bottom) {
                insetContent()
                    .background(.bar)
            }
        }
    }
}

private extension View {
    func floatingSafeAreaBar<InsetContent: View>(
        @ViewBuilder insetContent: @escaping () -> InsetContent
    ) -> some View {
        modifier(FloatingSafeAreaBarModifier(insetContent: insetContent))
    }
}

#if DEBUG
private enum ApexOnboardingPreview {

    static var insulinTypes: [InsulinType] { [.novolog, .humalog] }

    static func emptyEvents() -> ApexOnboardingModel.Events {
        ApexOnboardingModel.Events(didCreate: { _ in }, didFinish: { _ in }, didCancel: { _ in })
    }

    static func introModel() -> ApexOnboardingModel {
        ApexOnboardingModel(
            pumpManager: ApexPumpManager(state: ApexManagerState()),
            insulinTypes: insulinTypes, startAtSetup: false, events: emptyEvents()
        )
    }

    static func pairingModel(found: Bool) -> ApexOnboardingModel {
        let model = introModel()
        model.continueToPairing()
        model.serial = "12345678"
        if found { model.foundForPreview(address: "AA:BB:CC:DD:EE:FF") }
        return model
    }

    static func setupModel() -> ApexOnboardingModel {
        var state = ApexManagerState()
        state.serialNumber = "12345678"
        state.onboarded = true
        state.setupPending = true
        return ApexOnboardingModel(
            pumpManager: ApexPumpManager(state: state),
            insulinTypes: insulinTypes, startAtSetup: true, events: emptyEvents()
        )
    }
}

#Preview("Onboarding intro") {
    ApexOnboardingView(model: ApexOnboardingPreview.introModel(), cancel: {})
}

#Preview("Onboarding pairing search") {
    ApexOnboardingView(model: ApexOnboardingPreview.pairingModel(found: false), cancel: {})
}

#Preview("Onboarding pairing password") {
    ApexOnboardingView(model: ApexOnboardingPreview.pairingModel(found: true), cancel: {})
}

#Preview("Onboarding setup") {
    ApexOnboardingView(model: ApexOnboardingPreview.setupModel(), cancel: {})
}
#endif
