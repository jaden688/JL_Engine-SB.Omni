# Julia Invocation CLI

Run a turn through the same serialized `invoke_agent!` service used by the Julia HTTP API and A2A chat route:

```powershell
julia --project=. scripts/jl-engine.jl --agent SparkByte --backend noop-stub --message "hello"
```

`--agent` defaults to the configured MPF default. `--backend` is optional; use `noop-stub` for an offline echo check. `--telemetry` can point the command at a test or alternate JSONL event file. The default event path is `data/execution_events.jsonl`.

The CLI executes one model turn. It does not run BYTE's tool loop. MCP `run_turn` currently delegates to A2A JSON-RPC, and A2A chat, HTTP turns, and this CLI use the canonical Julia invocation service. Tool execution is not yet unified across those transports.
