internal import AemiJSON
internal import AemiJSONRPC
internal import AemiMCP
internal import ProjectModel
internal import ReportSupport
internal import SourceCorpus
internal import SwiftSearch
internal import SwiftSearchLSP

internal import enum SymbolFacts.AccessLevel

/// What the tools do, given the root they resolve paths against, the facts cache and the sourcekit-lsp sessions.
struct SearchTools: Sendable {
    /// The most results a tool returns.
    static let maximumLimit = 2000

    let root: String
    let cacheRoot: String?
    let languageServers: (any LanguageServerProvider)?
    private let presenter: PathPresenter

    init(root: String, cacheRoot: String?, languageServers: (any LanguageServerProvider)?) {
        self.root = root
        self.cacheRoot = cacheRoot
        self.languageServers = languageServers
        presenter = PathPresenter(root: root)
    }

    /// The tool `name`'s result as text; a bad argument or a failing query is the tool's error, an unknown tool a protocol
    /// error.
    func call(_ name: String, _ arguments: MCPToolArguments) async throws -> MCPToolResult {
        let text: [UInt8]
        do {
            switch name {
            case ToolCatalog.search: text = try await search(arguments)
            case ToolCatalog.usages: text = try await usages(arguments)
            case ToolCatalog.impact: text = try await impact(arguments)
            case ToolCatalog.workspaceSymbols: text = try await workspaceSymbols(arguments)
            case let tool where ToolCatalog.positionTools.contains(tool): text = try await position(tool, arguments)
            default: throw JSONRPCError(code: JSONRPCError.invalidParams, message: "unknown tool: \(name)")
            }
        } catch let error as MCPToolArguments.ValidationError {
            return .error(error.message)
        }
        return .text(String(decoding: text, as: UTF8.self))
    }

    /// A path as the tools report it: relative inside the root, absolute outside.
    func present(_ path: String) -> String {
        presenter.path(path)
    }

    /// A tool's path argument, absolute; refused unless it stays inside the root once `..` and links are resolved. The
    /// arguments come from an agent, whose input a document or a prompt can steer: the server reads the project it was
    /// started on, never another file on the machine.
    func resolve(_ path: String) throws -> String {
        // `canonical` removes `.` and `..` and follows links, so the comparison sees where the path really leads.
        let resolved = SourcePath.absolute(path, in: root)
        let base = SourcePath.canonical(root)
        guard resolved == base || resolved.hasPrefix(base.hasSuffix("/") ? base : base + "/") else {
            throw MCPToolArguments.ValidationError("'\(path)' is outside the project root \(root)")
        }
        return resolved
    }

    /// What a search tool returns.
    private struct SearchOutput: Encodable {
        let matches: [MatchRecord]
        let truncated: Bool
        let notes: [String]
    }

    private struct UsagesOutput: Encodable {
        let matches: [MatchRecord]
        let usages: [UsageRecord]
        let truncated: Bool
        let notes: [String]
    }

    private struct PositionOutput: Encodable {
        let symbol: String
        let locations: [String]?
        let calls: [CallRecord]?
        let hover: String?
        var notes: [String]? = nil
    }

    private struct CallRecord: Encodable {
        let symbol: String
        let kind: String
        let location: String
        let callSites: [String]
    }

    private struct SymbolRecord: Encodable {
        let name: String
        let kind: String
        let container: String?
        let location: String
    }

    private struct ImpactedRecord: Encodable {
        let distance: Int
        let match: MatchRecord
    }

    private struct ImpactOutput: Encodable {
        let targets: [MatchRecord]
        let impacted: [ImpactedRecord]
        let truncated: Bool
        let notes: [String]
    }

    // MARK: search_symbols, find_usages, find_impact

    func search(_ arguments: MCPToolArguments) async throws -> [UInt8] {
        let fuzzy = try arguments.bool("fuzzy") ?? false
        let workspace: SearchWorkspace
        let all: [SymbolMatch]
        let limit: Int
        if fuzzy {
            let text = try arguments.requiredString("query")
            let opened = try await openWorkspaceAndFilters(arguments)
            workspace = opened.workspace
            limit = opened.limit
            all = workspace.findFuzzy(
                text,
                kinds: opened.kinds,
                accessLevels: opened.accessLevels,
                containingType: opened.containingType,
                limit: limit + 1
            ).map(\.match)
        } else {
            let prepared = try await prepare(arguments)
            workspace = prepared.0
            limit = prepared.2
            all = try workspace.find(prepared.1)
        }
        let contextLines = try arguments.integer("context_lines", in: 0...SymbolContextOptions.maximumContextLines) ?? 0
        let options = SymbolContextOptions(
            linesBefore: contextLines, linesAfter: contextLines, signature: try arguments.bool("signature") ?? false,
            body: try arguments.bool("body") ?? false, documentation: try arguments.bool("documentation") ?? false,
            scope: try arguments.bool("scope") ?? false)
        var records: [MatchRecord] = []
        for match in all.prefix(limit) {
            let context =
                options.isEmpty
                ? nil
                : await SymbolContextExtractor.context(
                    file: match.file, line: match.line, column: match.column, options: options)
            records.append(MatchRecord(match, path: present, context: context))
        }
        return try Self.json(
            SearchOutput(matches: records, truncated: all.count > limit, notes: workspace.notes.map(\.message)))
    }

    func impact(_ arguments: MCPToolArguments) async throws -> [UInt8] {
        let (workspace, query, limit) = try await prepare(arguments)
        let maxDepth = try arguments.integer("max_depth", in: 1...10_000)
        let report = try workspace.impact(of: query, maxDepth: maxDepth)
        return try Self.json(
            ImpactOutput(
                targets: report.targets.map { MatchRecord($0, path: present) },
                impacted: report.impacted.prefix(limit).map {
                    ImpactedRecord(distance: $0.distance, match: MatchRecord($0.match, path: present))
                },
                truncated: report.impacted.count > limit,
                notes: workspace.notes.map(\.message)
            )
        )
    }

    func usages(_ arguments: MCPToolArguments) async throws -> [UInt8] {
        let (workspace, query, limit) = try await prepare(arguments)
        let report = try workspace.usages(of: query)
        return try Self.json(
            UsagesOutput(
                matches: report.matches.map { MatchRecord($0, path: present) },
                usages: report.usages.prefix(limit).map { UsageRecord($0, path: present) },
                truncated: report.usages.count > limit, notes: workspace.notes.map(\.message)))
    }

    private struct OpenedToolContext {
        let workspace: SearchWorkspace
        let kinds: Set<DeclarationKind>?
        let accessLevels: Set<AccessLevel>?
        let containingType: String?
        let limit: Int
    }

    private func openWorkspaceAndFilters(_ arguments: MCPToolArguments) async throws -> OpenedToolContext {
        let limit = try arguments.integer("limit", in: 1...Self.maximumLimit) ?? 100
        let kinds = try arguments.values("kind", of: DeclarationKind.self)
        let accessLevels = try arguments.values("access", of: AccessLevel.self)
        let containingType = try arguments.string("in_type")
        let paths = try arguments.strings("paths").map { try resolve($0) }
        let indexPath = try arguments.string("index_store_path").map { try resolve($0) }
        let wantsIndex = try arguments.bool("index_store") ?? false
        let index: SearchWorkspace.IndexStoreRequest = indexPath.map { .path($0) } ?? (wantsIndex ? .discover : .none)
        let workspace = try await SearchWorkspace.open(
            .init(
                paths: paths.isEmpty ? [root] : paths, exclude: try arguments.strings("exclude"), cacheRoot: cacheRoot,
                indexStore: index))
        return OpenedToolContext(
            workspace: workspace, kinds: kinds, accessLevels: accessLevels, containingType: containingType, limit: limit
        )
    }

    /// The workspace and query a search tool's arguments describe, and its limit.
    private func prepare(_ arguments: MCPToolArguments) async throws -> (SearchWorkspace, SymbolQuery, Int) {
        let text = try arguments.requiredString("query")
        let pattern: SymbolQuery.Pattern
        do {
            pattern = try QueryParser.parse(text)
        } catch {
            throw MCPToolArguments.ValidationError(error.description)
        }
        let opened = try await openWorkspaceAndFilters(arguments)
        let query = SymbolQuery(
            pattern: pattern, kinds: opened.kinds, accessLevels: opened.accessLevels,
            containingType: opened.containingType)
        return (opened.workspace, query, opened.limit)
    }

    // MARK: lsp_ tools

    func workspaceSymbols(_ arguments: MCPToolArguments) async throws -> [UInt8] {
        let query = try arguments.requiredString("query")
        let session = try await languageServer(for: try arguments.string("workspace").map(resolve) ?? root)
        let symbols = try await session.workspaceSymbols(query)
        return try Self.json(
            symbols.prefix(Self.maximumLimit).map {
                SymbolRecord(
                    name: $0.name, kind: $0.kind, container: $0.container,
                    location: "\(present($0.position.file)):\($0.position.line):\($0.position.column)")
            })
    }

    func position(_ tool: String, _ arguments: MCPToolArguments) async throws -> [UInt8] {
        let (position, symbol) = try await target(arguments)
        let workspace =
            try arguments.string("workspace").map(resolve)
            ?? ProjectLayout.discover(paths: [position.file])?.root ?? root
        let session = try await languageServer(for: workspace)
        let format = { (found: SourcePosition) in "\(self.present(found.file)):\(found.line):\(found.column)" }
        var output: PositionOutput
        switch tool {
        case ToolCatalog.definition:
            output = .init(
                symbol: symbol, locations: try await session.definition(at: position).map(format), calls: nil,
                hover: nil)
        case ToolCatalog.references:
            output = .init(
                symbol: symbol,
                locations: try await session.references(at: position).prefix(Self.maximumLimit).map(format), calls: nil,
                hover: nil)
        case ToolCatalog.implementations:
            output = .init(
                symbol: symbol, locations: try await session.implementations(at: position).map(format), calls: nil,
                hover: nil)
        case ToolCatalog.hover:
            output = .init(symbol: symbol, locations: nil, calls: nil, hover: try await session.hover(at: position))
        default:
            let calls =
                tool == ToolCatalog.callers
                ? try await session.callers(of: position) : try await session.callees(of: position)
            output = .init(
                symbol: symbol, locations: nil,
                calls: calls.prefix(Self.maximumLimit).map {
                    CallRecord(
                        symbol: $0.symbol.name, kind: $0.symbol.kind, location: format($0.symbol.position),
                        callSites: $0.callSites.map(format))
                }, hover: nil)
        }
        let readsIndex = tool != ToolCatalog.definition && tool != ToolCatalog.hover
        if readsIndex, output.locations?.isEmpty ?? true, output.calls?.isEmpty ?? true,
            try await !session.indexHasRecord(at: position)
        {
            output.notes = [LanguageServerSession.unindexedNote(position)]
        }
        return try Self.json(output)
    }

    /// The position a position tool's arguments name: `file`, `line`, `column`, or a `symbol` query that names exactly
    /// one declaration.
    private func target(_ arguments: MCPToolArguments) async throws -> (SourcePosition, String) {
        if let symbol = try arguments.string("symbol") {
            let pattern: SymbolQuery.Pattern
            do {
                pattern = try QueryParser.parse(symbol)
            } catch {
                throw MCPToolArguments.ValidationError(error.description)
            }
            let workspace = try await SearchWorkspace.open(.init(paths: [root], cacheRoot: cacheRoot))
            let matches = try workspace.find(SymbolQuery(pattern: pattern))
            guard matches.count == 1, let match = matches.first else {
                let candidates = matches.prefix(20).map { "\($0.qualifiedSelector) at \(present($0.file)):\($0.line)" }
                throw MCPToolArguments.ValidationError(
                    matches.isEmpty
                        ? "no declaration matches '\(symbol)'"
                        : "'\(symbol)' names \(matches.count) declarations; give a qualified name, a selector, or "
                            + "file/line/column: " + candidates.joined(separator: "; "))
            }
            return (SourcePosition(file: match.file, line: match.line, column: match.column), match.qualifiedSelector)
        }
        let file = try resolve(try arguments.requiredString("file"))
        guard let line = try arguments.integer("line", in: 1...10_000_000),
            let column = try arguments.integer("column", in: 1...1_000_000)
        else { throw MCPToolArguments.ValidationError("give 'file', 'line' and 'column', or 'symbol'") }
        let position = SourcePosition(file: file, line: line, column: column)
        return (position, "\(present(file)):\(line):\(column)")
    }

    private func languageServer(for workspace: String) async throws -> LanguageServerSession {
        guard let languageServers else {
            throw MCPToolArguments.ValidationError("this server runs without sourcekit-lsp")
        }
        return try await languageServers.session(for: workspace)
    }

    static func json(_ value: some Encodable) throws -> [UInt8] {
        try AemiJSON.JSONEncoder().encodeToBytes(value)
    }
}
