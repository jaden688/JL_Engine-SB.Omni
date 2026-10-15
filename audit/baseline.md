# Phase 0 Baseline

Date: 2026-10-15. Source: `jaden688/JL_Engine-SB.Omni`, default branch `main`, commit `9bd604e1fcee7eb40f462734d2e8d492e5ad3886`. The integration checkout is on `integration/github-harvest-20261015`; the branch was created from this commit. Before baseline testing, the working tree was clean. `Pkg.test()` completed with 67 passing assertions across four test sets: execute_code language handling (7), A2A discovery (24), A2A billing (7), and A2A protocol (29). No API credential or live model turn was used. The checkout remained clean after the test run.

The account inventory contains 79 repositories. The repository metadata endpoint identifies an SPDX license for 13; 66 have no GitHub `licenseInfo`, so any proposed import from those requires direct license-file and provenance review. Twelve repositories currently have no default branch commit and no tracked tree. Their empty status comes from the GitHub repository metadata and Git refs, not README contents alone.

## Existing runtime surfaces

- Julia/BYTE HTTP and WebSocket server: `BYTE/src/BYTE.jl`, default `127.0.0.1:8081`; `/`, `/health`, `/healthz`, and WebSocket upgrade. Unknown routes can delegate to the A2A handler.
- A2A server: `a2a_server.jl`, default `127.0.0.1:8082`; includes `/health`, `/.well-known/agent.json`, `/.well-known/agent-card.json`, and JSON-RPC task/message methods including `tasks/send`.
- MCP bridge: `mcp_server/server.py`, stdio by default; HTTP/SSE is an optional mode documented in the repo guide.
- Per-agent HTTP API candidate: `upgrades/AgentAPI.jl` is not wired by the base boot. Its request handler calls `process_turn`, while the current core exports `run_turn!`; it only has an IP allowlist and no credential authentication. `upgrades/AgentAPI_Integration.jl` edits `src/App.jl` by string replacement and is not acceptable as production integration.

The current `test/runtests.jl` exercises code execution and A2A behavior. It does not cover MPF round trips, per-agent HTTP isolation/authentication, tool authorization, concurrency, or split-weight operations.

## Integration-branch verification update

After the baseline, the integration branch added a CPU split-weight reference, draft MPF capsule transport, versioned profile adapter, and per-agent process-state isolation. The latest Julia package run passed 176/176 assertions across eight sets: execute_code 7, A2A discovery 24, A2A billing 7, A2A protocol 29, split weight 11, capsule transport 14, agent-state isolation 32, and SparkByte/Slappy/Balthazar profile compatibility 52. The capsule example also passed Python jsonschema Draft 2020-12 schema validation. This does not validate persistent runtime import/restore, endpoints, remote authentication, or model backends.
