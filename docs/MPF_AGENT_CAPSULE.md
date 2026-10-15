# MPF Agent Capsule and Portability

Status: draft transport contract. The Julia host now builds, structurally validates, encodes, and decodes this capsule shape. It does not yet validate against the JSON Schema file, import an agent into a running engine, or restore memory/behavior state in a clean process.

An MPF agent is an executable/configurable application unit. It carries its full MPF profile, backend selection, per-agent behavior state, memory snapshot reference, tool contracts and permission requirements, provenance, and optional externally exposed surfaces. A persona prompt alone is not a deployable agent. See the proposed [JSON Schema](../schema/transport/jl-agent-capsule-v1.schema.json) and [secret-free example](../schema/transport/sparkbyte-capsule.example.json).

The capsule identifies the agent application and its host requirements. It does not imply it contains an inference runtime or model weights. A remote provider/model reference requires that provider and operator-managed credentials on the destination. An optional local model artifact must be separately licensed, hashed, and verified. Secret values are prohibited; only environment or secret-store references may travel.

The transport functions are explicit: build_agent_capsule preserves the caller-provided full MPF profile; validate_agent_capsule checks required structural fields; encode_agent_capsule and decode_agent_capsule serialize and validate JSON. They do not execute tools or activate requested surfaces. Tool contracts must be supplied in normalized capsule form; automatic conversion of repository core_tools profiles is not implemented.

Import must validate schema and tool permissions, migrate supported profile versions, resolve secrets locally, and require explicit operator approval before enabling listeners or privileged tools. Import must not silently widen the source agent permissions. Agent state and memory must remain keyed by agent ID. This checkout does not yet meet those runtime gates.

The Open standard repository has v5 and v6 schema paths, but the inspected files share the same blob and still declare v5. Its license is PolyForm Noncommercial 1.0.0. No schema was copied from it; version migration and upstream licensing remain unresolved.
