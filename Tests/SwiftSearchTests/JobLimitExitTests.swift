import Foundation
import Testing

/// The built `swift-search` stops at a whole-job limit with 75, so a truncated search never reads as "nothing found".
@Suite(.serialized) struct JobLimitExitTests {
    private static let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private static func status(_ arguments: [String], environment: [String: String]) throws -> Int32 {
        let build = packageRoot.appending(path: ".build")
        let binary = try #require(
            ["debug", "release"].map { build.appending(path: "\($0)/swift-search") }
                .first { FileManager.default.isExecutableFile(atPath: $0.path) },
            "build swift-search first"
        )
        let process = Process()
        process.executableURL = binary
        process.arguments = arguments
        // The sanitizers' options too: under TSan the child is instrumented, and without its suppressions it reports
        // swift-subprocess's lock and exits nonzero.
        let base = ProcessInfo.processInfo.environment.filter { key, _ in
            ["PATH", "HOME", "TMPDIR"].contains(key)
                || ["TSAN_", "ASAN_", "LSAN_", "UBSAN_"].contains { key.hasPrefix($0) }
        }
        process.environment = base.merging(environment) { $1 }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        // nosemgrep: swift-process-wait-without-deadline
        process.waitUntilExit()
        return process.terminationStatus
    }

    @Test func `a whole-job limit stops a search with 75; without one it finds`() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "swift-search-limit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("struct A {}\n".utf8).write(to: root.appending(path: "A.swift"))
        try Data("struct B {}\n".utf8).write(to: root.appending(path: "B.swift"))
        let search = ["find", "A", root.path, "--no-cache"]
        #expect(try Self.status(search, environment: ["ANALYZER_MAX_FILES": "1"]) == 75)
        #expect(try Self.status(search, environment: ["ANALYZER_MAX_BYTES": "4"]) == 75)
        #expect(try Self.status(search, environment: [:]) == 0)
    }
}
