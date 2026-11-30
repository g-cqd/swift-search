import SwiftSearch
import Testing

@Suite("FuzzySymbolSearch & ImpactGraph")
struct FuzzyAndImpactTests {
    private static let sample = """
        struct NetworkSessionManager {
            func fetchRemoteConfiguration() -> String { "" }
            func refreshDashboard() -> String {
                fetchRemoteConfiguration()
            }
            func bootstrapApp() -> String {
                refreshDashboard()
            }
            func unrelatedHelper() {}
        }
        """

    @Test func fuzzyFindsCamelCaseAndTypos() {
        let symbols = SymbolExtractor.extract(source: Self.sample, path: "/tmp/Sample.swift")
        let table = SymbolTable([symbols])

        let camel = FuzzySymbolSearch.search("fetch remote config", in: table)
        #expect(camel.first?.match.name == "fetchRemoteConfiguration")

        let typo = FuzzySymbolSearch.search("refeshDashboard", in: table)
        #expect(typo.contains { $0.match.name == "refreshDashboard" })

        let filtered = FuzzySymbolSearch.search("Network", in: table, kinds: [.struct])
        #expect(filtered.map(\.match.name) == ["NetworkSessionManager"])
    }

    @Test func impactFindsTransitiveCallersAndReachability() throws {
        let symbols = SymbolExtractor.extract(source: Self.sample, path: "/tmp/Sample.swift")
        let table = SymbolTable([symbols])
        let graph = ImpactGraph(table: table)

        let target = try #require(
            SyntaxResolver.resolve(.name("fetchRemoteConfiguration"), in: table).first
        )
        let bootstrap = try #require(SyntaxResolver.resolve(.name("bootstrapApp"), in: table).first)
        let unrelated = try #require(SyntaxResolver.resolve(.name("unrelatedHelper"), in: table).first)

        #expect(graph.dependsOn(caller: bootstrap, callee: target))
        #expect(!graph.dependsOn(caller: unrelated, callee: target))

        let impacted = graph.impacted(by: [target])
        let byName = Dictionary(uniqueKeysWithValues: impacted.map { ($0.match.name, $0.distance) })
        #expect(byName["refreshDashboard"] == 1)
        #expect(byName["bootstrapApp"] == 2)
        #expect(byName["unrelatedHelper"] == nil)

        let directOnly = graph.impacted(by: [target], maxDepth: 1)
        #expect(directOnly.map(\.match.name) == ["refreshDashboard"])
    }
}
