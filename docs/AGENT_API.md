# Per-Agent HTTP API

`JLEngine.AgentAPIConfig` starts one authenticated HTTP server for one MPF agent. Each server constructs a fresh `JLEngineCore`, so behavior and in-memory history are independent across agents; requests on one server are serialized to protect the engine's mutable state.

```julia
using JLEngine

engine = JLEngineCore(config)
api = start_agent_api!(engine, AgentAPIConfig(
    "sparkbyte", "SparkByte";
    token=ENV["SPARKBYTE_API_TOKEN"],
    port=8088,
    backend_id="noop-stub",
))
try
    # Keep the server running while the host is active.
finally
    close_agent_api!(api)
end
```

The default bind is `127.0.0.1`. Non-loopback binding requires both `allow_remote=true` and an explicit peer IP allow-list. Every turn request also requires `Authorization: Bearer <token>`. Keep tokens in host configuration; do not put them in MPF exports. `agent_api_config` reads `hosted_api` (or legacy `api`) from the full MPF profile and obtains the token from an operator-supplied resolver.

Routes are `GET /health`, `GET /.well-known/agents.json`, and `POST /v1/agents/{id}/turn` with `{"message":"..."}`. Responses and errors are JSON with request and turn IDs. Events share `jl-engine-event/v1` with backend request traces. The configured `turn` scope gates inference calls. This API does not expose tool execution, does not start listeners from capsule import, and does not bridge routes into MCP or A2A automatically. Use `upgrades/AgentAPI.jl` as a compatibility entrypoint; `upgrades/AgentAPI_Integration.jl` contains explicit startup helpers and never patches source files.

API tests cover two authenticated servers, concurrent requests, route discovery, rejected unauthenticated calls, and independent memory. Remote TLS termination, token rotation, durable API telemetry, and tool-call routes still need implementation before remote production use.
