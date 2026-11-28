import Foundation
import XCTest
@testable import CadenceCore

final class UpdateSwapScriptTests: XCTestCase {
    private struct Sandbox { let root: URL; let script: URL; let newApp: URL; let target: URL; let backup: URL }

    private func sandbox() throws -> Sandbox {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("swap-test-\(UUID().uuidString)", isDirectory: true)
        let newApp = root.appendingPathComponent("new/App.app", isDirectory: true)
        let target = root.appendingPathComponent("install/App.app", isDirectory: true)
        let staging = root.appendingPathComponent("staging", isDirectory: true)
        for dir in [newApp, target, staging] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        try "new".write(to: newApp.appendingPathComponent("marker.txt"), atomically: true, encoding: .utf8)
        try "old".write(to: target.appendingPathComponent("marker.txt"), atomically: true, encoding: .utf8)
        return Sandbox(root: root, script: staging.appendingPathComponent("apply_update.sh"), newApp: newApp, target: target, backup: URL(fileURLWithPath: target.path + ".previous-999999"))
    }

    private func stub(_ root: URL, _ name: String, _ code: Int) throws -> String {
        let url = root.appendingPathComponent(name)
        try "#!/bin/sh\nexit \(code)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url.path
    }

    private func run(_ script: URL, _ env: [String: String]) throws -> Int32 {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = [script.path]
        p.environment = ProcessInfo.processInfo.environment.merging(env) { _, new in new }
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit(); return p.terminationStatus
    }

    private func marker(_ app: URL) -> String { (try? String(contentsOf: app.appendingPathComponent("marker.txt"), encoding: .utf8)) ?? "" }

    private func script(_ s: Sandbox) -> String {
        UpdateSwapScript.make(oldPID: 999999, newApp: s.newApp.path, targetApp: s.target.path, backupApp: s.backup.path, stagingDir: s.script.deletingLastPathComponent().path)
    }

    func testReplacesTheBundleAndDropsTheBackup() throws {
        let s = try sandbox(); let open = try stub(s.root, "open-ok.sh", 0)
        try script(s).write(to: s.script, atomically: true, encoding: .utf8)
        XCTAssertEqual(try run(s.script, ["UPDATE_OPEN_BIN": open]), 0)
        XCTAssertEqual(marker(s.target), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: s.backup.path))
    }

    func testRestoresTheBackupWhenCopyFails() throws {
        let s = try sandbox(); let open = try stub(s.root, "open-ok.sh", 0)
        try script(s).write(to: s.script, atomically: true, encoding: .utf8)
        XCTAssertNotEqual(try run(s.script, ["UPDATE_DITTO_BIN": "/usr/bin/false", "UPDATE_OPEN_BIN": open]), 0)
        XCTAssertEqual(marker(s.target), "old")
    }

    func testRestoresTheBackupWhenRelaunchFails() throws {
        let s = try sandbox(); let open = try stub(s.root, "open-fail.sh", 1)
        try script(s).write(to: s.script, atomically: true, encoding: .utf8)
        XCTAssertNotEqual(try run(s.script, ["UPDATE_OPEN_BIN": open]), 0)
        XCTAssertEqual(marker(s.target), "old")
    }
}
