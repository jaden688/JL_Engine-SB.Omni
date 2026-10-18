# Unified Architecture (Audit Target)

## Runtime boundary

The canonical host remains Julia: JLEngine core under src/JLEngine/, the BYTE loop and tool dispatch under BYTE/src/, the A2A surface in a2a_server.jl, and the Python MCP bridge in mcp_server/server.py. These are distinct surfaces over a shared engine. The current repository does not isolate one inference process per MPF agent.

Client UI, A2A and MCP surfaces call the Julia JLEngine host. A serialized `invoke_agent!` service now fronts HTTP turns, A2A chat, and the one-turn Julia CLI; MCP `run_turn` delegates through A2A. BYTE retains its own model/tool loop. Tool policy and host execution remain operator-owned. OpenRouter or a local backend is downstream of the loop. Capsule import/export has a clean-process stub-backend test, and the JulianMetaMorph adapter runs its local quarry scout CLI without activating discovered code.

## Agent application and model host

MPF profile data selects identity, behavioral instructions, tool capabilities, memory policy, and backend configuration. The model host executes inference. These are separate portability units: a capsule can describe an agent application while requiring a remote or local inference host. The Julia runtime exports and imports a capsule plus a hashed memory artifact, resolves secrets through a host callback, restores behavior/memory state, and has a clean-process stub-backend test. Imported tools remain declarations and surfaces are not started. The state map is still keyed by display name, and installation-to-installation compatibility is not yet verified.

MPF source-version findings and the supported reversible v5 wrapper are recorded in [MPF compatibility](MPF_COMPATIBILITY.md). The discovered v6 schema collision remains an explicit load error.

## Ingestion, tools, and evidence

Julia AutoIngest uses repository indexing and SQLite FTS. JulianMetaMorph includes a separate quarry and provenance-backed forge. BYTE can query Julian's local allow-listed scout or run its existing hunt CLI; the Julia adapter returns repository/path/license/allow status and explicitly does not activate code. Missing source SHAs are recorded as unavailable. Promotion from a candidate into BYTE's forge remains a separate operator-reviewed step.

BYTE's live forge persists tool version, owner, allowed agents, host-code-execution requirement, provenance, source SHA-256, and a validation receipt; its live dispatch and clean-process recovery test pass through Julia `invokelatest`. Implementations remain in BYTE's global registry, while dispatch checks the active agent's grant. The registry metadata itself is not a sandbox. The operator retains ownership of host execution. Remote listeners and privileged actions require explicit operator consent and destination authorization.

BYTE `dispatch` now applies a host allow-list and the MPF extension policy documented in [Tool Authorization](TOOL_AUTHORIZATION.md). Forge ownership and operator-approved sharing are checked at that dispatch boundary. MCP's direct database tools and A2A task handling still use separate paths, so system-wide authorization parity is not established.

`jl-engine-event/v1` provides request/agent/turn/model/tool identifiers, argument fingerprints, duration, bounded state snapshots, exception summaries, source SHA, and approval metadata. The managed Julia host appends core events and BYTE events to `data/execution_events.jsonl`; authenticated per-agent API traces query only their own agent ID. BYTE's legacy detailed telemetry log remains alongside the shared redacted event store. Capsule functions emit through the optional sink, but MPF migration and split experiments do not yet emit events. Deterministic replay, task recovery, and provider-equivalence traces remain incomplete.

## Research boundary

The account scan found no verified reversible weight-sharding implementation. The new research/split_weights module is an optional CPU reference, not a production backend. The separate .NET branch experiment performs activation alignment/fusion and must remain distinct from weight partitioning. Device, quality, latency, and portability claims require measured receipts. See [split-weight inventory](../audit/split_weight_inventory.md), [split-weight architecture](SPLIT_WEIGHT_ARCHITECTURE.md), [merge decisions](../audit/merge_decisions.md), and [remaining gaps](../audit/remaining_gaps.md).

## Verified baseline surfaces

At the audited target SHA, BYTE defaults to localhost port 8081 with root/health and WebSocket handling; A2A defaults to localhost port 8082 with health, agent cards, and JSON-RPC task/message routes; MCP defaults to stdio, with optional HTTP/SSE mode. The Julia host now has separate authenticated per-agent HTTP handles with health/discovery, turns, and scoped trace queries. Each API handle owns a fresh core instance. Tool execution routes and direct MCP/A2A tool parity are not enabled. Durable event logging exists, while task supervision, deterministic replay, and restart recovery remain incomplete. See [per-agent API usage and limits](AGENT_API.md) and the [CLI usage](CLI.md). Capsule file lifecycle is tested at the same-checkout process boundary, with the limitations documented above.
