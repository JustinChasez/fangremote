import XCTest
@testable import FangRemote

@MainActor
final class ViewerWindowTests: XCTestCase {
    func testDownloadDestinationStaysInFolderAndNeverOverwrites() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func name(_ s: String) -> String? {
            let url = ViewerWindowController.downloadDestination(for: s, in: folder)
            XCTAssertEqual(url?.deletingLastPathComponent().path, folder.path)
            return url?.lastPathComponent
        }
        XCTAssertEqual(name("a.txt"), "a.txt")
        XCTAssertEqual(name("../../evil.sh"), "evil.sh")
        XCTAssertEqual(name(".."), "download")
        try Data().write(to: folder.appendingPathComponent("a.txt"))
        XCTAssertEqual(name("a.txt"), "a 2.txt")
    }
}
