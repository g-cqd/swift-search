# Changelog

All notable changes to `swift-search` are documented here.

## Unreleased

- Use `AemiMCP.MCPToolArguments` directly in `SwiftSearchMCP`, removing the duplicate local `ToolArguments` helper.
- Enforce `--identity index` on `find` and `usages` (exit code 78 when no index store is available) and add `Scripts/determinism.sh`.
- Repin `analyzerkit` (`72ed6f1`), `aemi` (`b5d3d8a` — SIMD `LineIndex` via `AemiKernels`), `AemiJSON`, `AemiRegex`, and `AemiMCP`.
- Delegate MCP protocol handling to `AemiMCP` while keeping `SwiftSearchMCP` tools and API.
