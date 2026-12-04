internal import AemiSearch
internal import AemiText
public import SymbolFacts

/// Ranked fuzzy / BM25F + trigram search over a ``SymbolTable``'s declarations, powered by `AemiSearch`.
///
/// Supports camelCase/snake_case sub-word splits, prefix/substring matches, 1–2 edit typo forgiveness, and
/// BM25F field boosting (preferring primary type/function declarations and public API symbols) without
/// requiring a compiler build or index store.
public enum FuzzySymbolSearch {
    /// A declaration matched by fuzzy/BM25F ranking, with its relevance score.
    public struct RankedMatch: Sendable, Hashable {
        public let match: SymbolMatch
        public let score: Double

        public init(match: SymbolMatch, score: Double) {
            self.match = match
            self.score = score
        }
    }

    /// Default BM25F field multipliers prioritizing top-level types, protocols, functions, and public API surfaces.
    public static let defaultFieldBoosts: [String: [String: Double]] = [
        "kind": [
            "struct": 1.35, "class": 1.35, "protocol": 1.35, "actor": 1.35,
            "enum": 1.3, "function": 1.2, "typealias": 1.15,
        ],
        "access": [
            "open": 1.25, "public": 1.25, "package": 1.1,
            "internal": 1.0, "fileprivate": 0.9, "private": 0.85,
        ],
    ]

    /// Searches `table` using `AemiSearch`'s Block-Max BM25F + trigram engine and returns ranked matches filtered by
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
        expands: Bool = true,
        fieldBoosts: [String: [String: Double]] = defaultFieldBoosts
    ) -> [RankedMatch] {
        let trimmed = text.trimmedWhitespaceAndNewlines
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
            let fields: [String: String] = [
                "kind": candidate.kind.rawValue,
                "access": candidate.accessLevel.rawValue,
            ]
            index.add(SearchDocument(text: docText, fields: fields))
            candidates.append(candidate)
        }
        guard !candidates.isEmpty else { return [] }

        let cap = limit.map { max(1, $0) } ?? candidates.count
        let hits = index.search(
            SearchQuery(trimmed, limit: cap, expands: expands, fieldBoosts: fieldBoosts)
        )
        let ranked = hits.map { hit in
            RankedMatch(match: candidates[Int(hit.document)], score: hit.score)
        }
        return ranked.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.match < rhs.match
        }
    }
}
