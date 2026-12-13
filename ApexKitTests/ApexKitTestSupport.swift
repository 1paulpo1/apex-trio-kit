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

enum RecordedAlertKind: Equatable {
    case issue
    case retract
}

struct RecordedAlert: Equatable {
    let kind: RecordedAlertKind
    let identifier: LoopKit.Alert.Identifier
}

/// A gate an alert issue can wait at: while it is shut, `wait()` suspends until `open()` is called,
/// and once open every later wait passes at once. `onEnter` fires after the wait is registered, so a
/// test that hears it knows the issue is truly suspended and `open()` cannot be missed.
final class AlertIssueGate {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var opened = false
    var onEnter: (() -> Void)?

    func wait() async {
        lock.lock()
        if opened {
            lock.unlock()
            return
        }
        let onEnter = self.onEnter
        lock.unlock()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if opened {
                lock.unlock()
                continuation.resume()
                return
            }
            self.continuation = continuation
            lock.unlock()
            onEnter?()
        }
    }

    func open() {
        lock.lock()
        opened = true
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume()
    }
}

/// The reservoir value handed back by the recording delegate, at the date and volume it was given.
private struct RecordedReservoirValue: ReservoirValue {
    let startDate: Date
    let unitVolume: Double
}

/// Records the pump events and the alerts handed to the app delegate; every other callback is a no-op.
final class RecordingPumpManagerDelegate: PumpManagerDelegate {
    private(set) var receivedEvents: [NewPumpEvent] = []
    var onEvents: (() -> Void)?
    var onAlert: (() -> Void)?
    /// When set, an issue waits at this gate (suspended, unrecorded) until the gate opens.
    var issueGate: AlertIssueGate?
    var automaticDosingEnabled = true
    var automatedTreatmentState: AutomatedTreatmentState?
    var detectedSystemTimeOffset: TimeInterval = 0

    private let alertLock = NSLock()
    private var alertRecords: [RecordedAlert] = []

    var recordedAlerts: [RecordedAlert] {
        alertLock.lock()
        defer { alertLock.unlock() }
        return alertRecords
    }

    var recordedKinds: [RecordedAlertKind] { recordedAlerts.map(\.kind) }

    private func recordAlert(kind: RecordedAlertKind, identifier: LoopKit.Alert.Identifier) {
        alertLock.lock()
        alertRecords.append(RecordedAlert(kind: kind, identifier: identifier))
        alertLock.unlock()
        onAlert?()
    }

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
    func pumpManager(_ pumpManager: PumpManager, didReadReservoirValue units: Double, at date: Date, completion: @escaping (Result<(newValue: ReservoirValue, lastValue: ReservoirValue?, areStoredValuesContinuous: Bool), Error>) -> Void) {
        completion(.success((
            newValue: RecordedReservoirValue(startDate: date, unitVolume: units),
            lastValue: nil,
            areStoredValuesContinuous: true
        )))
    }
    func pumpManager(_ pumpManager: PumpManager, didAdjustPumpClockBy adjustment: TimeInterval) {}
    func pumpManagerDidUpdateState(_ pumpManager: PumpManager) {}
    func pumpManager(_ pumpManager: PumpManager, didRequestBasalRateScheduleChange basalRateSchedule: BasalRateSchedule, completion: @escaping (Error?) -> Void) {
        completion(nil)
    }
    func startDateToFilterNewPumpEvents(for manager: PumpManager) -> Date { Date() }
    func pumpManager(_ pumpManager: PumpManager, didUpdate status: PumpManagerStatus, oldStatus: PumpManagerStatus) {}
    func deviceManager(_ manager: DeviceManager, logEventForDeviceIdentifier deviceIdentifier: String?, type: DeviceLogEntryType, message: String, completion: ((Error?) -> Void)?) {}
    func issueAlert(_ alert: LoopKit.Alert) async {
        if let issueGate { await issueGate.wait() }
        recordAlert(kind: .issue, identifier: alert.identifier)
    }
    func retractAlert(identifier: LoopKit.Alert.Identifier) async { recordAlert(kind: .retract, identifier: identifier) }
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
