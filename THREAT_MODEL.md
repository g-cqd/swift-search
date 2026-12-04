# Threat model

swift-search answers questions about a Swift project's declarations, from the command line and as an MCP server that
coding agents call. An agent's arguments are untrusted: a document or a prompt the agent read can steer them. The
project's sources and index store are as trusted as the project. The operator who starts the server, its root, the
toolchain and sourcekit-lsp are trusted.

## Inputs

| Input | Source | Trust | Limit | Tests |
|---|---|---|---|---|
| MCP tool paths (`paths`, `file`, `index_store_path`) | agent | untrusted | must stay inside the server's root once `..` and links are resolved; refused otherwise | `refuses a path outside the root, spelled absolute, with dot-dot, or through a link` |
| MCP queries and arguments | agent | untrusted | a query has a length limit and a grammar; limits, kinds and line/column numbers are range-checked; bad arguments are a tool error, never a crash | `refuses a query longer than the limit`, `refuses a malformed query`, `reports bad arguments as a tool error` |
| MCP protocol messages | agent | untrusted | malformed JSON and unknown methods get JSON-RPC errors | `answers protocol errors with their JSON-RPC codes` |
| The project's sources | the project | partly trusted | a file too deep to walk is reported, not walked; exclusions are honoured; a line outside the file returns nothing | `reports a file too deep to walk instead of walking it`, `leaves out the paths an exclusion names`, `returns nothing for a line outside the file` |
| sourcekit-lsp | toolchain | trusted | only an absolute path to the server is accepted, found beside the toolchain's libIndexStore | `refuses a relative server path and says why`, `finds the server beside the toolchain's libIndexStore` |
| The operator, the root and the runner | operator | trusted | — | |

## Trust boundaries

- **Agent → server.** Everything in a tool call is checked: paths are confined to the root the operator started the
  server on, queries and numbers are bounded, malformed requests are answered with errors.
- **Server → project.** The server reads the project's sources and index store; deep files are reported, not
  walked.
- **Server → sourcekit-lsp.** Started from an absolute path beside the toolchain, never from a name an agent gives.

## Residual risks

- The root itself is the operator's choice: started on a home directory, the server can read every Swift file in it.
