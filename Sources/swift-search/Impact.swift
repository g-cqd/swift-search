internal import AnalyzerCLI
internal import ArgumentParser
internal import ReportSupport
internal import SwiftSearch

/// `swift-search impact`: transitive callers / symbols impacted by changing the declarations a query names.
struct Impact: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Find declarations directly or transitively referencing the declarations a query names."
    )

    @Argument(help: "Name, Type.member, selector f(x:), /regex/ or USR.")
    var query: String

    @Option(name: .customLong("max-depth"), help: "Maximum call/reference hop distance (default: unbounded).")
    var maxDepth: Int?

    @OptionGroup(title: "Input") var input: SearchInputOptions
    @OptionGroup(title: "Filters") var filters: FilterOptions
    @OptionGroup(title: OptionGroupTitle.output) var output: FormatOptions
    @OptionGroup(title: OptionGroupTitle.cache) var cache: CacheOptions
    @OptionGroup(title: OptionGroupTitle.index) var index: IndexOptions

    private struct ImpactedRecord: Encodable {
        let distance: Int
        let match: MatchRecord
    }

    private struct Report: Encodable {
        let query: String
        let targets: [MatchRecord]
        let impacted: [ImpactedRecord]
    }

    func validate() throws {
        if let maxDepth, maxDepth < 1 { throw ValidationError("--max-depth must be at least 1") }
    }

    func run() async throws {
        try await runReportingErrors {
            let unlimited = try filters.query(self.query)
            let query = SymbolQuery(
                pattern: unlimited.pattern, kinds: unlimited.kinds, accessLevels: unlimited.accessLevels,
                containingType: unlimited.containingType)
            let workspace = try await SearchWorkspace.openEnforcingIdentity(input: input, cache: cache, index: index)
            Output.notes(workspace.notes, quiet: output.quiet)
            let report = try workspace.impact(of: query, maxDepth: maxDepth)
            let impacted = filters.limit.map { Array(report.impacted.prefix($0)) } ?? report.impacted
            let writer = Output(output)
            switch output.format {
            case .json:
                try writer.json(
                    ReportEnvelope(
                        Report(
                            query: self.query,
                            targets: report.targets.map { MatchRecord($0, path: writer.path) },
                            impacted: impacted.map {
                                ImpactedRecord(distance: $0.distance, match: MatchRecord($0.match, path: writer.path))
                            }
                        ),
                        tool: ToolInfo.name,
                        version: ToolInfo.version,
                        runNotes: workspace.notes,
                        skippedFiles: workspace.skippedFiles
                    )
                )
            case .xcode:
                for item in impacted {
                    let m = item.match
                    try writer.write(
                        XcodeDiagnostic.line(
                            path: writer.path(m.file), line: m.line, column: m.column, severity: "note",
                            rule: nil,
                            message: "impact (depth \(item.distance)): \(m.kind.rawValue) '\(m.qualifiedSelector)'"
                        ) + "\n"
                    )
                }
            case .text:
                for item in impacted {
                    let record = MatchRecord(item.match, path: writer.path)
                    try writer.write("[\(item.distance)] \(writer.text(record))\n")
                }
            }
            if report.targets.isEmpty, !output.quiet { Diagnostics.note("no declaration matches '\(self.query)'") }
            return workspace.status(matchCount: impacted.count)
        }
    }
}
