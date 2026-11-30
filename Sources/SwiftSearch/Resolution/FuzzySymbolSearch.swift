internal import AemiSearch

/// Ranked fuzzy / BM25 + trigram search over a ``SymbolTable``'s declarations, powered by `AemiSearch`.
///
/// Supports camelCase/snake_case sub-word splits, prefix/substring matches, and 1–2 edit typo forgiveness
/// without requiring a compiler build or index store.
public enum FuzzySymbolSearch {
    /// A declaration matched by fuzzy/BM25 ranking, with its relevance score.
    public struct RankedMatch: Sendable, Hashable {
        public let match: SymbolMatch
        public let score: Double

        public init(match: SymbolMatch, score: Double) {
            self.match = match
            self.score = score
        }
    }

    /// Searches `table` using `AemiSearch`'s BM25 + trigram engine and returns ranked matches filtered by
    /// `kinds`, `accessLevels`, `containingType`, and capped at `limit`.
    ///
    /// Deterministic: ties on score break by canonical `SymbolMatch` ordering (`file`, `line`, `column`, `name`).
    public static func search(
        _ text: String,
        in table: SymbolTable,
        kinds: Set<DeclarationKind>? = nil,
        accessLevels: Set<AccessLevel>? = nil,
        containingType: String? = nil,
        limit: Int? = nil,
        expands: Bool = true
    ) -> [RankedMatch] {
        let trimmed = text.trimmingWhitespace()
        guard !trimmed.isEmpty, !table.entries.isEmpty else { return [] }
        let index = SearchIndex()
        var candidates: [SymbolMatch] = []
        candidates.reserveCapacity(table.entries.count)

        let filter = SymbolQuery(
            pattern: .name(trimmed),
            kinds: kinds,
            accessLevels: accessLevels,
            containingType: containingType
        )
        for entry in table.entries {
            let candidate = SymbolMatch(entry.declaration, file: entry.file)
            guard filter.admits(candidate) else { continue }
            let docText =
                candidate.qualifiedName + " " + candidate.name + " " + candidate.kind.rawValue
                + (candidate.signature.map { " " + $0.display } ?? "")
            index.add(SearchDocument(text: docText))
            candidates.append(candidate)
        }
        guard !candidates.isEmpty else { return [] }

        let cap = limit.map { max(1, $0) } ?? candidates.count
        let hits = index.search(SearchQuery(trimmed, limit: cap, expands: expands))
        let ranked = hits.map { hit in
            RankedMatch(match: candidates[Int(hit.document)], score: hit.score)
        }
        return ranked.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.match < rhs.match
        }
    }
}
