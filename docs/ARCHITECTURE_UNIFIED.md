# Unified Architecture (Audit Target)

## Runtime boundary

The canonical host remains Julia: JLEngine core under src/JLEngine/, the BYTE loop and tool dispatch under BYTE/src/, the A2A surface in a2a_server.jl, and the Python MCP bridge in mcp_server/server.py. These are distinct surfaces over a shared engine. The current repository does not isolate one inference process per MPF agent.

Client UI, A2A and MCP surfaces call the Julia JLEngine host. The host applies behavior, signals, state and MPF profile; stores memory in SQLite and can use AutoIngest; then BYTE runs the model/tool loop. Tool policy and host execution remain operator-owned. OpenRouter or a local backend is downstream of the loop. Capsule import/export and a JulianMetaMorph adapter are proposed interfaces, not completed links.

## Agent application and model host

MPF profile data selects identity, behavioral instructions, tool capabilities, memory policy, and backend configuration. The model host executes inference. These are separate portability units: a capsule can describe an agent application while requiring a remote or local inference host. The Julia runtime exports and imports a capsule plus a hashed memory artifact, resolves secrets through a host callback, restores behavior/memory state, and has a clean-process stub-backend test. Imported tools remain declarations and surfaces are not started. The state map is still keyed by display name, and installation-to-installation compatibility is not yet verified.

## Ingestion, tools, and evidence

Julia AutoIngest uses repository indexing and SQLite FTS. JulianMetaMorph includes separate quarry and provenance-backed forge code; equivalent files already exist nested in the target. A future adapter should return provenance-bearing records and require sanctioned promotion before activation.

The BYTE tool registry and platform tool forges should converge on one contract containing tool ID/version, input/output schema, host permission requirements, provenance, and test receipt. The operator retains ownership of host execution. Remote listeners and privileged actions require explicit operator consent and destination authorization.

## Research boundary

The account scan found no verified reversible weight-sharding implementation. The new research/split_weights module is an optional CPU reference, not a production backend. The separate .NET branch experiment performs activation alignment/fusion and must remain distinct from weight partitioning. Device, quality, latency, and portability claims require measured receipts. See [split-weight inventory](../audit/split_weight_inventory.md), [split-weight architecture](SPLIT_WEIGHT_ARCHITECTURE.md), [merge decisions](../audit/merge_decisions.md), and [remaining gaps](../audit/remaining_gaps.md).

## Verified baseline surfaces

At the audited target SHA, BYTE defaults to localhost port 8081 with root/health and WebSocket handling; A2A defaults to localhost 8082 with health, agent cards, and JSON-RPC task/message routes; MCP defaults to stdio, with optional HTTP/SSE mode. The Julia host now has separate authenticated per-agent HTTP server handles with health/discovery and a turn endpoint. Each handle owns a fresh core instance and serializes its own turns. Tool execution routes and direct MCP/A2A bridging are not enabled by this API. Unified telemetry/replay is still incomplete. See [per-agent API usage and limits](AGENT_API.md). Capsule file lifecycle is tested at the same-checkout process boundary, with the limitations documented above.
