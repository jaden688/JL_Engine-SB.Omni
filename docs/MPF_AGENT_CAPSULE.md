# MPF Agent Capsule and Portability

Status: draft transport contract. The Julia host now builds, structurally validates, encodes, and decodes this capsule shape. It does not yet validate against the JSON Schema file, import an agent into a running engine, or restore memory/behavior state in a clean process.

An MPF agent is an executable/configurable application unit. It carries its full MPF profile, backend selection, per-agent behavior state, memory snapshot reference, tool contracts and permission requirements, provenance, and optional externally exposed surfaces. A persona prompt alone is not a deployable agent. See the proposed [JSON Schema](../schema/transport/jl-agent-capsule-v1.schema.json) and [secret-free example](../schema/transport/sparkbyte-capsule.example.json).

The capsule identifies the agent application and its host requirements. It does not imply it contains an inference runtime or model weights. A remote provider/model reference requires that provider and operator-managed credentials on the destination. An optional local model artifact must be separately licensed, hashed, and verified. Secret values are prohibited; only environment or secret-store references may travel.

The runtime envelope is jl-mpf-runtime/v1. load_mpf_agent_profile and migrate_mpf_profile wrap legacy unversioned repository profiles without dropping or rewriting profile properties. The loader explicitly rejects upstream mpf-v5/mpf-v6 until a consistent authoritative schema and migration mapping exist. build_agent_capsule preserves the full profile and derives a non-executable declaration for each core_tools family tool. Where the source lacks input/output schemas, the declaration is marked declaration-only-missing-io-schema and requires operator approval; it cannot be treated as an executable tool contract.

validate_agent_capsule checks required structure and secret references; encode_agent_capsule and decode_agent_capsule serialize and validate JSON. They do not execute tools or activate requested surfaces. set_agent! now snapshots and restores behavior-grid position, aperture/emotion state, rhythm, modulation state, gait, stability, and dynamic trait weight under the selected agent name. This state is process-local; persistence and capsule restore are not implemented.

Import must validate schema and tool permissions, migrate supported profile versions, resolve secrets locally, and require explicit operator approval before enabling listeners or privileged tools. Import must not silently widen the source agent permissions. Agent state and memory must remain keyed by agent ID. This checkout does not yet meet those runtime gates.

The Open standard repository has v5 and v6 schema paths, but the inspected files share the same blob and still declare v5. Its license is PolyForm Noncommercial 1.0.0. No schema was copied from it; version migration and upstream licensing remain unresolved.
