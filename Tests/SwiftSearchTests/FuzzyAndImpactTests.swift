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

    @Test func bm25fFieldBoostRanksPublicTypeAheadOfPrivateProperty() {
        let code = """
            public struct TokenCache {}
            struct Wrapper {
                private var tokenCache: Int = 0
            }
            """
        let symbols = SymbolExtractor.extract(source: code, path: "/tmp/Boost.swift")
        let table = SymbolTable([symbols])
        let results = FuzzySymbolSearch.search("TokenCache", in: table)
        #expect(results.count >= 2)
        #expect(results[0].match.name == "TokenCache")
        #expect(results[0].match.kind == .struct)
        #expect(results[0].score > results[1].score)
    }

    @Test func impactGraphRespectsCompilerResolvedUSREdgesOverSyntacticOverloads() throws {
        let code = """
            struct WorkerA {
                func execute() {}
            }
            struct WorkerB {
                func execute() {}
            }
            func callOnlyA(_ a: WorkerA) {
                a.execute()
            }
            """
        let symbols = SymbolExtractor.extract(source: code, path: "/tmp/Overload.swift")
        let table = SymbolTable([symbols])
        let allExec = try SyntaxResolver.resolve(.name("execute"), in: table)
        let execA = try #require(allExec.first { $0.containingType == "WorkerA" })
        let execB = try #require(allExec.first { $0.containingType == "WorkerB" })
        let callLine = 8  // `a.execute()` inside `callOnlyA`

        // Supply compiler-resolved usages: ONLY WorkerA.execute is called at line 8; WorkerB.execute has 0 callers.
        let graph = ImpactGraph(table: table) { match in
            if match.location == execA.location {
                return [
                    Usage(
                        file: "/tmp/Overload.swift", line: callLine, column: 7, role: .call,
                        symbol: execA.qualifiedSelector, isResolved: true)
                ]
            }
            if match.location == execB.location { return [] }
            return nil
        }

        let impactedA = graph.impacted(by: [execA])
        #expect(impactedA.map(\.match.name) == ["callOnlyA"])
        #expect(graph.impacted(by: [execB]).isEmpty)
    }
}
