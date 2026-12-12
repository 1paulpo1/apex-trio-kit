import ApexCore
import Foundation
import LoopKit
import LoopKitUI
import XCTest
@testable import ApexKit

final class TestLog: ApexLog {
    private(set) var lines: [String] = []
    func debug(_ message: String) { lines.append("D " + message) }
    func info(_ message: String) { lines.append("I " + message) }
    func warn(_ message: String) { lines.append("W " + message) }
    func error(_ message: String) { lines.append("E " + message) }
}

/// Records the pump events handed to the app delegate; every other callback is a no-op.
final class RecordingPumpManagerDelegate: PumpManagerDelegate {
    private(set) var receivedEvents: [NewPumpEvent] = []
    var onEvents: (() -> Void)?
    var automaticDosingEnabled = true
    var automatedTreatmentState: AutomatedTreatmentState?
    var detectedSystemTimeOffset: TimeInterval = 0

    func pumpManager(_ pumpManager: PumpManager, hasNewPumpEvents events: [NewPumpEvent], lastReconciliation: Date?, replacePendingEvents: Bool, completion: @escaping (Error?) -> Void) {
        receivedEvents.append(contentsOf: events)
        onEvents?()
        completion(nil)
    }

    func pumpManagerBLEHeartbeatDidFire(_ pumpManager: PumpManager) {}
    func pumpManagerMustProvideBLEHeartbeat(_ pumpManager: PumpManager) -> Bool { false }
    func pumpManagerWantsDeletion(_ pumpManager: PumpManager) async {}
    func pumpManagerPumpWasReplaced(_ pumpManager: PumpManager) {}
    func pumpManager(_ pumpManager: PumpManager, didUpdatePumpRecordsBasalProfileStartEvents pumpRecordsBasalProfileStartEvents: Bool) {}
    func pumpManager(_ pumpManager: PumpManager, didError error: PumpManagerError) {}
    func pumpManager(_ pumpManager: PumpManager, didReadReservoirValue units: Double, at date: Date, completion: @escaping (Result<(newValue: ReservoirValue, lastValue: ReservoirValue?, areStoredValuesContinuous: Bool), Error>) -> Void) {}
    func pumpManager(_ pumpManager: PumpManager, didAdjustPumpClockBy adjustment: TimeInterval) {}
    func pumpManagerDidUpdateState(_ pumpManager: PumpManager) {}
    func pumpManager(_ pumpManager: PumpManager, didRequestBasalRateScheduleChange basalRateSchedule: BasalRateSchedule, completion: @escaping (Error?) -> Void) {}
    func startDateToFilterNewPumpEvents(for manager: PumpManager) -> Date { Date() }
    func pumpManager(_ pumpManager: PumpManager, didUpdate status: PumpManagerStatus, oldStatus: PumpManagerStatus) {}
    func deviceManager(_ manager: DeviceManager, logEventForDeviceIdentifier deviceIdentifier: String?, type: DeviceLogEntryType, message: String, completion: ((Error?) -> Void)?) {}
    func issueAlert(_ alert: LoopKit.Alert) async {}
    func retractAlert(identifier: LoopKit.Alert.Identifier) async {}
    func doesIssuedAlertExist(identifier: LoopKit.Alert.Identifier) async throws -> Bool { false }
    func lookupAllUnretracted(managerIdentifier: String) async throws -> [LoopKit.PersistedAlert] { [] }
    func lookupAllUnacknowledgedUnretracted(managerIdentifier: String) async throws -> [LoopKit.PersistedAlert] { [] }
    func recordRetractedAlert(_ alert: LoopKit.Alert, at date: Date) async throws {}
}

@MainActor
final class CoordinatorDelegateMock: PumpManagerOnboardingDelegate, CompletionDelegate {
    func pumpManagerOnboarding(didCreatePumpManager pumpManager: PumpManagerUI) {}
    func pumpManagerOnboarding(didOnboardPumpManager pumpManager: PumpManagerUI) {}
    func pumpManagerOnboarding(didPauseOnboarding pumpManager: PumpManagerUI) {}
    func completionNotifyingDidComplete(_ object: CompletionNotifying) {}
}

extension XCTestCase {

    /// A fresh folder under the system temporary directory, removed when the test ends.
    func makeTemporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ApexKitTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// `ApexManagerState.init?(rawState:)` reads one `state` string.
    func managerState(rawJSON: String) -> ApexManagerState? {
        ApexManagerState(rawState: ["state": rawJSON])
    }
}
