import LoopKit
import LoopKitUI
import SwiftUI
import UIKit

final class ApexUncertaintyModel: ObservableObject {
    private let pumpManager: ApexPumpManager

    init(_ pumpManager: ApexPumpManager) {
        self.pumpManager = pumpManager
    }

    /// Read live on every access, so the screen shows the uncertainty as it is now rather than
    /// as it was when the screen opened. The view re-renders when it is presented again; there
    /// is no observer keeping it current in between.
    var uncertain: Bool { pumpManager.status.deliveryIsUncertain }
}

struct ApexUncertaintyView: View {
    @ObservedObject var model: ApexUncertaintyModel
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("A bolus was sent to the pump, but the pump did not confirm it. The history shows the full ordered dose. Check the pump's own history before dosing again.")
                .fixedSize(horizontal: false, vertical: true)
            Text(model.uncertain ? "The pump's delivery is still uncertain." : "The pump's delivery is no longer uncertain.")
                .font(.headline)
            Text("The app will clear this after the next successful reconciliation.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            Button("I checked the pump", action: done)
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)
        }
        .padding()
        .navigationTitle("Delivery Uncertain")
        .navigationBarTitleDisplayMode(.inline)
    }
}

final class ApexUncertaintyCoordinator: UINavigationController, CompletionNotifying {
    weak var completionDelegate: CompletionDelegate?
    init(pumpManager: ApexPumpManager) {
        super.init(navigationBarClass: UINavigationBar.self, toolbarClass: UIToolbar.self)
        let model = ApexUncertaintyModel(pumpManager)
        let screen = UIHostingController(rootView: ApexUncertaintyView(model: model, done: { [weak self] in
            guard let self else { return }
            self.completionDelegate?.completionNotifyingDidComplete(self)
        }))
        screen.title = "Delivery Uncertain"
        setViewControllers([screen], animated: false)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
