internal import ControlFlow

/// Transitive caller / impact graph over a ``SymbolTable``, accelerated by `AnalyzerKit`'s
/// `ControlFlow.ReachabilityIndex` (Tarjan SCC condensation + O'Reach 64-hub positive cut +
/// 128-bit bidirectional BFL + GRAIL interval pruning).
///
/// Builds a directed reference graph (`caller -> callee`) across the corpus declarations and answers both
/// direct/transitive impact queries (`impacted(by:)`) and pairwise reachability (`dependsOn(_:target:)`).
public struct ImpactGraph: Sendable {
    /// One declaration impacted by a target symbol, along with its shortest hop distance (`1` = direct caller).
    public struct ImpactedSymbol: Sendable, Hashable, Comparable {
        public let match: SymbolMatch
        /// Number of call/reference hops from this symbol to the changed target (`1` = direct).
        public let distance: Int

        public init(match: SymbolMatch, distance: Int) {
            self.match = match
            self.distance = distance
        }

        public static func < (lhs: Self, rhs: Self) -> Bool {
            if lhs.distance != rhs.distance { return lhs.distance < rhs.distance }
            return lhs.match < rhs.match
        }
    }

    /// All declarations indexed as graph vertices `0..<declarations.count`.
    public let declarations: [SymbolMatch]
    /// Forward `caller -> callees` reachability index (SCC + GRAIL).
    private let reachability: ReachabilityIndex
    /// Reverse adjacency `callee -> callers` (sorted, deduplicated) for shortest-hop impact traversal.
    private let reverseAdjacency: [[Int]]
    private let indexByLocation: [String: Int]

    /// Builds a deterministic symbol reference graph from `table`, optionally consulting `resolvedUses`
    /// (for example, compiler-resolved USR cross-references from `IndexStoreResolver` under `--identity index`).
    ///
    /// When `resolvedUses` returns a non-nil list of usages for a declaration, those exact compiler-resolved sites
    /// supply its incoming caller edges instead of syntactic name matching. Otherwise falls back to syntactic
    /// references inside enclosing declarations (innermost span wins).
    public init(
        table: SymbolTable,
        resolvedUses: ((SymbolMatch) -> [Usage]?)? = nil
    ) {
        let entries = table.entries
        let count = entries.count
        var matches: [SymbolMatch] = []
        matches.reserveCapacity(count)
        var byLocation: [String: Int] = [:]
        byLocation.reserveCapacity(count)
        var byFile: [String: [(index: Int, start: Int, end: Int)]] = [:]
        var byName: [String: [Int]] = [:]

        for (i, entry) in entries.enumerated() {
            let match = SymbolMatch(entry.declaration, file: entry.file)
            matches.append(match)
            byLocation[match.location] = i
            byFile[entry.file, default: []].append((i, entry.declaration.line, entry.declaration.endLine))
            byName[entry.declaration.name, default: []].append(i)
        }
        for file in byFile.keys {
            byFile[file]?.sort {
                if $0.start != $1.start { return $0.start < $1.start }
                return ($0.end - $0.start) < ($1.end - $1.start)
            }
        }

        func enclosingDeclaration(in file: String, line refLine: Int) -> Int? {
            guard let spans = byFile[file] else { return nil }
            var enclosing: Int?
            var bestWidth = Int.max
            for span in spans {
                if span.start > refLine { break }
                if refLine <= span.end {
                    let width = span.end - span.start
                    if width < bestWidth {
                        bestWidth = width
                        enclosing = span.index
                    }
                }
            }
            return enclosing
        }

        var forwardSets = [Set<Int>](repeating: [], count: count)
        var reverseSets = [Set<Int>](repeating: [], count: count)
        var resolvedByIndex = [Bool](repeating: false, count: count)

        if let resolvedUses {
            for (callee, match) in matches.enumerated() {
                guard let usages = resolvedUses(match) else { continue }
                resolvedByIndex[callee] = true
                for usage in usages {
                    guard let caller = enclosingDeclaration(in: usage.file, line: usage.line),
                        caller != callee
                    else { continue }
                    forwardSets[caller].insert(callee)
                    reverseSets[callee].insert(caller)
                }
            }
        }

        for (targetName, targetIndices) in byName {
            let unresolvedTargets = targetIndices.filter { !resolvedByIndex[$0] }
            guard !unresolvedTargets.isEmpty else { continue }
            let uses = table.uses(of: targetName)
            guard !uses.isEmpty else { continue }
            for use in uses {
                guard let caller = enclosingDeclaration(in: use.file, line: use.reference.line) else { continue }
                let baseLast = use.reference.base?.split(separator: ".").last.map(String.init)
                for callee in unresolvedTargets where callee != caller {
                    // Skip references explicitly qualified with another known type.
                    if let baseLast, table.typeNames.contains(baseLast),
                        let calleeContainer = matches[callee].containingType,
                        calleeContainer != baseLast
                    {
                        continue
                    }
                    forwardSets[caller].insert(callee)
                    reverseSets[callee].insert(caller)
                }
            }
        }

        let forward = forwardSets.map { $0.sorted() }
        let reverse = reverseSets.map { $0.sorted() }
        self.declarations = matches
        self.reachability = ReachabilityIndex(nodeCount: count, adjacency: forward)
        self.reverseAdjacency = reverse
        self.indexByLocation = byLocation
    }

    /// Returns whether `caller` transitively depends on `callee` (`O(1)` negative pruning via GRAIL).
    public func dependsOn(caller: SymbolMatch, callee: SymbolMatch) -> Bool {
        guard let from = indexByLocation[caller.location], let to = indexByLocation[callee.location] else {
            return false
        }
        return reachability.canReach(from: from, to: to)
    }

    /// All declarations that directly or transitively reference any of `targets`, ordered by shortest hop distance
    /// then canonical location. Optionally bounded by `maxDepth`.
    public func impacted(by targets: [SymbolMatch], maxDepth: Int? = nil) -> [ImpactedSymbol] {
        let seeds = targets.compactMap { indexByLocation[$0.location] }
        guard !seeds.isEmpty else { return [] }
        let limit = maxDepth ?? Int.max
        var distance = [Int](repeating: -1, count: declarations.count)
        var queue: [Int] = []
        queue.reserveCapacity(seeds.count)
        for seed in seeds where distance[seed] == -1 {
            distance[seed] = 0
            queue.append(seed)
        }

        var head = 0
        var results: [ImpactedSymbol] = []
        while head < queue.count {
            let current = queue[head]
            head += 1
            let nextDepth = distance[current] + 1
            if nextDepth > limit { continue }
            for caller in reverseAdjacency[current] where distance[caller] == -1 {
                distance[caller] = nextDepth
                queue.append(caller)
                results.append(ImpactedSymbol(match: declarations[caller], distance: nextDepth))
            }
        }
        return results.sorted()
    }
}
