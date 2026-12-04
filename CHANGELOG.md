# Changelog

All notable changes to `swift-search` are documented here.

## [`v0.1.10`](release-notes/v0.1.10.md) (2026-12-04)

- v0.1.9 was tagged but not published. MCP tool paths stay inside the server's root; the Linux archive ships no ICU; whole-job limits exit 75.

## [`v0.1.3`](release-notes/v0.1.3.md) (2026-12-01)

- Rebuild on `AnalyzerKit` v0.8.1 and the aligned Aemi ring (`Aemi` cc43d16, `AemiJSON` 6a621cb, `AemiMCP` 6f4693d, `AemiRegex` e6fc40d, `AemiSearch` c588dfc).

## [`v0.1.2`](release-notes/v0.1.2.md) (2026-12-01)

- Restore `ToolInfo.swift` and finalize Linux sanitizer CI configuration for release.

## [`v0.1.1`](release-notes/v0.1.1.md) (2026-12-01)

- Update Linux ASan leak suppression for split `AemiJSONEngine` module and mark Linux TSan advisory (Swift 6.4.1 Linux `Synchronization.Mutex` futex false positive).

## [`v0.1.0`](release-notes/v0.1.0.md) (2026-12-01)

- Add `swift-search find --fuzzy` (and MCP `search_symbols` `fuzzy: true`) backed by `AemiSearch` BM25 + trigram ranking (camelCase splits & typo tolerance).
- Add `swift-search impact` (and MCP `find_impact`) for transitive caller/impact queries backed by `analyzerkit`'s `ControlFlow.ReachabilityIndex` (SCC + GRAIL).
- Re-export `AccessLevel` directly from `analyzerkit/SymbolFacts`.
- Use `AemiMCP.MCPToolArguments` directly in `SwiftSearchMCP`, removing the duplicate local `ToolArguments` helper.
- Enforce `--identity index` on `find` and `usages` (exit code 78 when no index store is available) and add `Scripts/determinism.sh`.
- Repin `analyzerkit` (`72ed6f1`), `aemi` (`b5d3d8a` — SIMD `LineIndex` via `AemiKernels`), `AemiJSON`, `AemiRegex`, and `AemiMCP`.
- Delegate MCP protocol handling to `AemiMCP` while keeping `SwiftSearchMCP` tools and API.

- [`v0.1.6`](release-notes/v0.1.6.md) (2026-12-01) — Suppress Linux TSan `Synchronization.Mutex` false positive on `AemiJSONRPC.JSONRPCConnection`.
- [`v0.1.5`](release-notes/v0.1.5.md) (2026-12-01) — Refreshes `THIRD_PARTY_LICENSES.md` and pins `AnalyzerKit` `v0.8.3`.
- [`v0.1.4`](release-notes/v0.1.4.md) (2026-12-01) — BM25F field boosting in `FuzzySymbolSearch`, IndexStore USR-backed `ImpactGraph`; `AnalyzerKit` `v0.8.2` (`87ebb49`) & `AemiSearch` (`fe4aea7`).
