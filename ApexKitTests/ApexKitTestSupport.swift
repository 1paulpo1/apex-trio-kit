import ApexCore
import Foundation
import XCTest
@testable import ApexKit

final class TestLog: ApexLog {
    private(set) var lines: [String] = []
    func debug(_ message: String) { lines.append("D " + message) }
    func info(_ message: String) { lines.append("I " + message) }
    func warn(_ message: String) { lines.append("W " + message) }
    func error(_ message: String) { lines.append("E " + message) }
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
