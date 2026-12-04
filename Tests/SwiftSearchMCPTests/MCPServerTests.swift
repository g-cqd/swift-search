import AemiJSON
import Foundation
import Synchronization
import Testing

@testable import SwiftSearch
@testable import SwiftSearchLSP
@testable import SwiftSearchMCP

/// A directory of Swift files under the temporary directory, spelled as the corpus spells it.
private struct Project {
    let root: String

    init() throws {
        root =
            FileManager.default.temporaryDirectory.appendingPathComponent("swift-search-mcp-\(UUID().uuidString)")
            .standardized.resolvingSymlinksInPath().path
        try FileManager.default.createDirectory(atPath: root + "/Sources", withIntermediateDirectories: true)
        try """
        /// Talks to the API.
        public struct Client {
            public func fetch(id: Int) -> String { "" }
        }
        func run(client: Client) { _ = client.fetch(id: 1) }
        """.write(toFile: root + "/Sources/Client.swift", atomically: true, encoding: .utf8)
    }

    func remove() { try? FileManager.default.removeItem(atPath: root) }
}

private func server(_ project: Project, languageServers: (any LanguageServerProvider)? = nil) -> MCPServer {
    MCPServer(root: project.root, cacheRoot: nil, languageServers: languageServers)
}

private func call(_ server: MCPServer, _ line: String) async throws -> JSON {
    let answer = try #require(await server.handle(Array(line.utf8)))
    return try AemiJSON.parse(answer).root
}

/// The JSON a tool wrote as its text content.
private func toolText(_ answer: JSON) throws -> JSON {
    try AemiJSON.parse(try #require(answer["result"]["content"][index: 0]["text"].string)).root
}

/// A provider that is never asked: the tools that need it are only listed.
private struct UnusedProvider: LanguageServerProvider {
    func session(for workspace: String) async throws -> LanguageServerSession {
        throw LanguageServerError.serverNotFound("not in tests")
    }
}

@Suite struct MCPServerTests {
    @Test(arguments: [("2025-06-18", "2025-06-18"), ("2024-11-05", "2024-11-05"), ("1999-01-01", "2025-11-25")])
    func `answers the offered protocol version when it knows it, its newest otherwise`(
        offered: String, answered: String
    )
        async throws
    {
        let project = try Project()
        defer { project.remove() }
        let answer = try await call(
            server(project),
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"\#(offered)"}}"#)
        #expect(answer["result"]["protocolVersion"].string == answered)
        #expect(answer["result"]["serverInfo"]["name"].string == "swift-search")
        #expect(answer["id"].int == 1)
    }

    @Test func `lists the sourcekit-lsp tools only when it has sourcekit-lsp`() async throws {
        let project = try Project()
        defer { project.remove() }
        let request = #"{"jsonrpc":"2.0","id":"a","method":"tools/list"}"#
        let without = try await call(server(project), request)["result"]["tools"].arrayValue.map(\.name.stringValue)
        let with = try await call(server(project, languageServers: UnusedProvider()), request)["result"]["tools"]
            .arrayValue.map(\.name.stringValue)
        #expect(without == ["search_symbols", "find_usages", "find_impact"])
        #expect(with.count == 10)
        #expect(with.contains("lsp_callers"))
    }

    @Test func `searches symbols with their context, paths relative to the root`() async throws {
        let project = try Project()
        defer { project.remove() }
        let answer = try await call(
            server(project),
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"search_symbols","arguments":{"query":"Client","kind":"struct","documentation":true}}}"#
        )
        #expect(answer["result"]["isError"].bool == false)
        let matches = try toolText(answer)["matches"].arrayValue
        #expect(matches.map(\.location.stringValue) == ["Sources/Client.swift:2:15"])
        #expect(matches.first?["context"]["documentation"]["summary"].string == "Talks to the API.")
    }

    @Test func `finds usages`() async throws {
        let project = try Project()
        defer { project.remove() }
        let answer = try await call(
            server(project),
            #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"find_usages","arguments":{"query":"Client.fetch(id:)"}}}"#
        )
        let usages = try toolText(answer)["usages"].arrayValue
        #expect(usages.map(\.location.stringValue) == ["Sources/Client.swift:5:39"])
        #expect(usages.first?["resolved"].bool == false)
    }

    @Test(arguments: [
        #"{"query":""}"#, #"{"query":"a..b"}"#, #"{"query":"x","limit":0}"#, #"{"query":"x","kind":"widget"}"#,
        #"{"query":"x","paths":"missing"}"#, #"{"query":"s:4main1xV"}"#,
    ])
    func `reports bad arguments as a tool error`(arguments: String) async throws {
        let project = try Project()
        defer { project.remove() }
        let answer = try await call(
            server(project),
            #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"search_symbols","arguments":\#(arguments)}}"#
        )
        #expect(answer["result"]["isError"].bool == true)
        #expect(answer["result"]["content"][index: 0]["text"].string?.isEmpty == false)
    }

    @Test func `refuses a path outside the root, spelled absolute, with dot-dot, or through a link`() async throws {
        let project = try Project()
        defer { project.remove() }
        let outside = FileManager.default.temporaryDirectory.appending(
            path: "swift-search-outside-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        try Data("struct Secret {}\n".utf8).write(to: outside.appending(path: "Secret.swift"))
        try FileManager.default.createSymbolicLink(atPath: project.root + "/Out", withDestinationPath: outside.path)
        let server = server(project)
        for path in [outside.path, "../" + outside.lastPathComponent, "Out", "Sources/../../"] {
            let answer = try await call(
                server,
                #"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"search_symbols","arguments":{"query":"Secret","paths":["\#(path)"]}}}"#
            )
            #expect(answer["result"]["isError"].bool == true, "\(path)")
            #expect(answer["result"]["content"][index: 0]["text"].string?.contains("outside the project root") == true)
        }
        let inside = try await call(
            server,
            #"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"search_symbols","arguments":{"query":"Client","paths":["Sources"]}}}"#
        )
        #expect(inside["result"]["isError"].bool == false)
    }

    @Test func `answers protocol errors with their JSON-RPC codes`() async throws {
        let project = try Project()
        defer { project.remove() }
        let server = server(project)
        #expect(try await call(server, "not json")["error"]["code"].int == -32700)
        #expect(try await call(server, "[1]")["error"]["code"].int == -32600)
        #expect(
            try await call(server, #"{"jsonrpc":"2.0","id":5,"method":"resources/list"}"#)["error"]["code"].int
                == -32601)
        #expect(
            try await call(server, #"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"nope"}}"#)[
                "error"][
                    "code"
                ].int == -32602)
        #expect(await server.handle(Array(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8)) == nil)
    }

    @Test func `sends no answer to a request the client cancelled`() async throws {
        let project = try Project()
        defer { project.remove() }
        let server = server(project)
        _ = await server.handle(
            Array(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":7}}"#.utf8))
        #expect(await server.handle(Array(#"{"jsonrpc":"2.0","id":7,"method":"ping"}"#.utf8)) == nil)
        #expect(await server.handle(Array(#"{"jsonrpc":"2.0","id":8,"method":"ping"}"#.utf8)) != nil)
    }
}

/// Collects what the transport writes. Uses an actor rather than `Mutex` so Linux ThreadSanitizer models
/// synchronization cleanly across concurrent Swift concurrency workers.
private actor Collected: MessageSink {
    private var stored: [String] = []

    func write(_ bytes: [UInt8]) async throws {
        stored.append(String(decoding: bytes, as: UTF8.self))
    }

    func snapshot() -> [String] { stored }
}

@Suite struct MCPStdioTests {
    /// Lines arrive in blocks (roadmap 0007, H8): one cut across two blocks, several in one, CRLF, a blank line.
    @Test func `answers each line, refuses an overlong one, and stops at the end of the input`() async throws {
        let project = try Project()
        defer { project.remove() }
        let overlong = String(repeating: "x", count: MCPStdio.maximumLineLength + 1)
        let input = Array(
            (#"{"jsonrpc":"2.0","id":1,"method":"ping"}"# + "\n\n" + overlong + "\n"
                + #"{"jsonrpc":"2.0","id":2,"method":"ping"}"# + "\r\n" + #"{"jsonrpc":"2.0","id":3,"method":"ping"}"#
                + "\n").utf8)
        let output = Collected()
        await MCPStdio.serve(server(project), input: input.chunked(by: 17), output: output, pool: nil)
        let lines = await output.snapshot()
        #expect(lines.count == 4)
        #expect(lines.allSatisfy { $0.hasSuffix("\n") })
        for id in 1...3 { #expect(lines.contains { $0.contains(#""id":\#(id)"#) }) }
        #expect(lines.contains { $0.contains("-32700") })
    }

    /// Standard input is read a block at a time from a descriptor (AemiJSONRPC `FileDescriptorChunks`), not a byte at a
    /// time: a megabyte of requests through a pipe is answered whole.
    @Test func `serves a megabyte of requests from a pipe`() async throws {
        let project = try Project()
        defer { project.remove() }
        var ends: [Int32] = [0, 0]
        #expect(unsafe pipe(&ends) == 0)
        let (readEnd, writeEnd) = (ends[0], ends[1])
        let count = 2_000
        let padding = String(repeating: " ", count: 500)
        var input: [UInt8] = []
        for id in 1...count { input += Array(#"{"jsonrpc":"2.0","id":\#(id),"method":"ping"\#(padding)}"#.utf8) + [10] }
        #expect(input.count > 1 << 20)
        let payload = input
        let writer = Thread {
            payload.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var offset = 0
                while offset < raw.count {
                    let written = unsafe write(writeEnd, base + offset, raw.count - offset)
                    guard written > 0 else { break }
                    offset += written
                }
            }
            close(writeEnd)
        }
        writer.start()
        let output = Collected()
        await MCPStdio.serve(server(project), descriptor: readEnd, output: output, pool: nil)
        close(readEnd)
        #expect(await output.snapshot().count == count)
    }
}

extension Array where Element == UInt8 {
    /// The bytes in blocks of `size`, as an asynchronous sequence that can throw, as standard input is read.
    fileprivate func chunked(by size: Int) -> AsyncThrowingStream<[UInt8], any Error> {
        AsyncThrowingStream { continuation in
            for start in stride(from: 0, to: count, by: size) {
                continuation.yield(Array(self[start..<Swift.min(start + size, count)]))
            }
            continuation.finish()
        }
    }
}
