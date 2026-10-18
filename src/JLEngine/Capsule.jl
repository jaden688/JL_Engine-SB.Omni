using SHA
"""Version of the JL Agent Application Capsule transport contract."""
const AGENT_CAPSULE_VERSION = "jl-agent-capsule/v1"

_capsule_dict(value) = value isa AbstractDict
_capsule_get(value, key, default=nothing) = value isa AbstractDict ? get(value, key, default) : default

function _validate_capsule_artifact!(errors::Vector{String}, reference, label::AbstractString)
    reference === nothing && return
    if !_capsule_dict(reference)
        push!(errors, "$label must be an artifact reference object or null")
        return
    end
    for field in ("uri", "license")
        _capsule_get(reference, field) isa AbstractString || push!(errors, "$label.$field is required")
    end
    digest = _capsule_get(reference, "sha256")
    digest isa AbstractString && occursin(r"^[a-fA-F0-9]{64}$", digest) ||
        push!(errors, "$label.sha256 must be a 64-digit SHA-256 value")
end

function validate_agent_capsule(capsule)
    errors = String[]
    capsule isa AbstractDict || return ["capsule must be an object"]

    get(capsule, "capsule_version", nothing) == AGENT_CAPSULE_VERSION ||
        push!(errors, "capsule_version must be $(AGENT_CAPSULE_VERSION)")

    agent = _capsule_get(capsule, "agent")
    _capsule_dict(agent) || return vcat(errors, ["agent must be an object"])
    agent_id = _capsule_get(agent, "id")
    agent_id isa AbstractString && occursin(r"^[a-zA-Z0-9][a-zA-Z0-9._-]{0,127}$", agent_id) ||
        push!(errors, "agent.id must be a stable identifier")
    _capsule_get(agent, "name") isa AbstractString || push!(errors, "agent.name must be a string")

    mpf = _capsule_get(agent, "mpf")
    if !_capsule_dict(mpf)
        push!(errors, "agent.mpf must be an object")
    else
        _capsule_get(mpf, "schema_version") == MPF_RUNTIME_PROFILE_VERSION ||
            push!(errors, "agent.mpf.schema_version must be $(MPF_RUNTIME_PROFILE_VERSION)")
        source_version = _capsule_get(mpf, "source_schema_version", MPF_LEGACY_PROFILE_VERSION)
        source_version isa AbstractString || push!(errors, "agent.mpf.source_schema_version must be a string")
        source_version in (MPF_LEGACY_PROFILE_VERSION, MPF_RUNTIME_PROFILE_VERSION) ||
            push!(errors, "agent.mpf.source_schema_version is unsupported")
        _capsule_dict(_capsule_get(mpf, "profile")) || push!(errors, "agent.mpf.profile must be an object")
        extensions = _capsule_get(mpf, "extensions", Dict{String, Any}())
        _capsule_dict(extensions) || push!(errors, "agent.mpf.extensions must be an object")
    end

    runtime = _capsule_get(capsule, "runtime")
    if !_capsule_dict(runtime)
        push!(errors, "runtime must be an object")
    else
        _capsule_get(runtime, "host") isa AbstractString || push!(errors, "runtime.host is required")
        backend = _capsule_get(runtime, "backend")
        if !_capsule_dict(backend)
            push!(errors, "runtime.backend must be an object")
        else
            _capsule_get(backend, "provider") isa AbstractString || push!(errors, "runtime.backend.provider is required")
            _capsule_get(backend, "model") isa AbstractString || push!(errors, "runtime.backend.model is required")
        end
        _validate_capsule_artifact!(errors, _capsule_get(runtime, "runtime_artifact"), "runtime.runtime_artifact")
    end

    tools = _capsule_get(capsule, "tools")
    if !(tools isa AbstractVector)
        push!(errors, "tools must be an array")
    else
        for (index, tool) in enumerate(tools)
            if !_capsule_dict(tool)
                push!(errors, "tools[$index] must be an object")
                continue
            end
            for field in ("id", "version", "contract_status")
                _capsule_get(tool, field) isa AbstractString || push!(errors, "tools[$index].$field is required")
            end
            for field in ("input_schema", "output_schema", "provenance")
                _capsule_dict(_capsule_get(tool, field)) || push!(errors, "tools[$index].$field must be an object")
            end
            _capsule_get(tool, "permissions") isa AbstractVector || push!(errors, "tools[$index].permissions must be an array")
            permissions = _capsule_get(tool, "permissions", Any[])
            permissions isa AbstractVector && all(item -> item isa AbstractString, permissions) ||
                push!(errors, "tools[$index].permissions entries must be strings")
        end
    end

    state = _capsule_get(capsule, "state")
    if !_capsule_dict(state)
        push!(errors, "state must be an object")
    else
        _capsule_dict(_capsule_get(state, "behavior")) || push!(errors, "state.behavior must be an object")
        memory = _capsule_get(state, "memory")
        if !_capsule_dict(memory)
            push!(errors, "state.memory must be an object")
        else
            _capsule_get(memory, "mode") isa AbstractString || push!(errors, "state.memory.mode is required")
            haskey(memory, "snapshot") || push!(errors, "state.memory.snapshot is required (use null when absent)")
            _validate_capsule_artifact!(errors, _capsule_get(memory, "snapshot"), "state.memory.snapshot")
        end
    end

    surfaces = _capsule_get(capsule, "surfaces", Any[])
    if !(surfaces isa AbstractVector)
        push!(errors, "surfaces must be an array")
    else
        allowed_protocols = Set(("http", "mcp", "a2a", "websocket"))
        for (index, surface) in enumerate(surfaces)
            if !_capsule_dict(surface)
                push!(errors, "surfaces[$index] must be an object")
                continue
            end
            _capsule_get(surface, "protocol") in allowed_protocols || push!(errors, "surfaces[$index].protocol is unsupported")
            _capsule_get(surface, "enabled") isa Bool || push!(errors, "surfaces[$index].enabled must be boolean")
            auth = _capsule_get(surface, "auth", "operator-managed")
            auth in ("operator-managed", "none") || push!(errors, "surfaces[$index].auth is invalid")
        end
    end

    secrets = _capsule_get(capsule, "secrets")
    if !(secrets isa AbstractVector)
        push!(errors, "secrets must be an array")
    else
        for (index, secret) in enumerate(secrets)
            if !_capsule_dict(secret)
                push!(errors, "secrets[$index] must be an object")
                continue
            end
            _capsule_get(secret, "name") isa AbstractString || push!(errors, "secrets[$index].name is required")
            ref = _capsule_get(secret, "secret_ref")
            ref isa AbstractString && occursin(r"^(env|secretstore):.+$", ref) ||
                push!(errors, "secrets[$index].secret_ref must be an opaque env: or secretstore: reference")
            haskey(secret, "value") && push!(errors, "secrets[$index].value is forbidden; store only a reference")
            extra = setdiff(Set(string(key) for key in keys(secret)), Set(("name", "secret_ref")))
            isempty(extra) || push!(errors, "secrets[$index] may contain only name and secret_ref")
        end
    end
    return errors
end

function encode_agent_capsule(capsule)
    errors = validate_agent_capsule(capsule)
    isempty(errors) || throw(ArgumentError("Invalid agent capsule: " * join(errors, "; ")))
    return JSON3.write(capsule)
end

function decode_agent_capsule(serialized::AbstractString)
    capsule = try
        _materialize_json(JSON3.read(serialized))
    catch error
        throw(ArgumentError("Invalid capsule JSON: $(sprint(showerror, error))"))
    end
    errors = validate_agent_capsule(capsule)
    isempty(errors) || throw(ArgumentError("Invalid agent capsule: " * join(errors, "; ")))
    return capsule
end

"""
    build_agent_capsule(agent_id, agent_name, mpf_profile; backend, behavior,
                        memory_mode, memory_snapshot=nothing, tools=[], surfaces=[], secrets=[])

Build a transport value from an MPF profile and explicit runtime contracts. This function
does not activate tools, expose surfaces, resolve secrets, or restore memory.
"""
function build_agent_capsule(
    agent_id::AbstractString,
    agent_name::AbstractString,
    mpf_profile::AbstractDict;
    backend::AbstractDict,
    behavior::AbstractDict,
    memory_mode::AbstractString,
    memory_snapshot=nothing,
    tools=nothing,
    surfaces=Any[],
    secrets=Any[],
    host::AbstractString="JLEngine Julia",
)
    mpf_envelope = migrate_mpf_profile(mpf_profile)
    normalized_tools = tools === nothing ? mpf_tool_contracts(mpf_envelope["profile"]) : _materialize_json(tools)
    capsule = Dict{String, Any}(
        "capsule_version" => AGENT_CAPSULE_VERSION,
        "agent" => Dict{String, Any}(
            "id" => String(agent_id),
            "name" => String(agent_name),
            "mpf" => mpf_envelope,
        ),
        "runtime" => Dict{String, Any}(
            "host" => String(host),
            "runtime_artifact" => nothing,
            "backend" => _materialize_json(backend),
        ),
        "tools" => normalized_tools,
        "state" => Dict{String, Any}(
            "behavior" => _materialize_json(behavior),
            "memory" => Dict{String, Any}("mode" => String(memory_mode), "snapshot" => memory_snapshot),
        ),
        "surfaces" => _materialize_json(surfaces),
        "secrets" => _materialize_json(secrets),
    )
    errors = validate_agent_capsule(capsule)
    isempty(errors) || throw(ArgumentError("Invalid agent capsule: " * join(errors, "; ")))
    return capsule
end

"""
    export_agent_capsule(engine, path; agent_id=lowercase(agent name), secrets=[])

Write a complete JSON capsule and its private memory artifact beside it. Secret values
are excluded; only caller-supplied opaque references are serialized.
"""
function export_agent_capsule(engine, path::AbstractString;
        agent_id=lowercase(replace(engine.current_agent_name, r"[^A-Za-z0-9._-]" => "-")),
        secrets=Any[], surfaces=Any[])
    name = engine.current_agent_name
    profile = deepcopy(engine.current_agent_data)
    runtime_state = _capture_agent_runtime_state(engine)
    memory = deepcopy(get(engine.memory_system.agent_store, name, Dict{String, Any}()))
    memory_path = abspath(String(path) * ".memory.json")
    mkpath(dirname(abspath(path)))
    open(memory_path, "w") do io
        JSON3.write(io, memory)
    end
    memory_ref = Dict{String, Any}(
        "uri" => basename(memory_path),
        "sha256" => bytes2hex(sha256(read(memory_path))),
        "license" => "private-agent-memory",
    )
    backend = deepcopy(get(engine.capsule_backends, name, Dict{String, Any}(
        "provider" => "openrouter", "model" => DEFAULT_OPENROUTER_MODEL,
    )))
    pop!(backend, "api_key", nothing)
    capsule = build_agent_capsule(
        String(agent_id), name, profile;
        backend=backend,
        behavior=runtime_state,
        memory_mode=String(get(get(profile, "memory", Dict{String, Any}()), "mode", "HYBRID")),
        memory_snapshot=memory_ref,
        tools=mpf_tool_contracts(profile),
        surfaces=surfaces,
        secrets=secrets,
    )
    open(abspath(path), "w") do io
        write(io, encode_agent_capsule(capsule))
    end
    _emit_telemetry!(engine.telemetry_sink, telemetry_event(
        "capsule_exported";
        agent_id=String(agent_id), agent_name=name,
        state_snapshot=Dict("capsule_version" => AGENT_CAPSULE_VERSION, "memory_artifact" => basename(memory_path)),
    ))
    return capsule
end

"""
    restore_agent_capsule!(engine, path; secret_resolver, authorize_tool)

Load a capsule into this host's in-memory agent registry. The host's explicit resolver
may provide secret values; values are attached only to the runtime backend and never
written back to the capsule. Tool declarations are retained as contracts and are not
made executable by import.
"""
function restore_agent_capsule!(engine, path::AbstractString;
        secret_resolver=(name, reference) -> nothing,
        authorize_tool=(contract) -> false)
    capsule = decode_agent_capsule(read(path, String))
    agent = capsule["agent"]
    name = String(agent["name"])
    id = String(agent["id"])
    mpf = agent["mpf"]
    profile = deepcopy(mpf["profile"])
    registry = get(profile, "agent_registry", Dict{String, Any}())
    metadata = registry isa AbstractDict ? registry : Dict{String, Any}()
    engine.capsule_agent_data[name] = profile
    engine.mpf_profiles[name] = MPFProfile(
        agent_file="capsule:" * id,
        default_memory_mode=String(get(capsule["state"]["memory"], "mode", "HYBRID")),
        default_backend_id=String(get(capsule["runtime"]["backend"], "provider", "noop")),
        drive_type=get(metadata, "drive_type", nothing),
        tags=[String(tag) for tag in get(metadata, "tags", Any[]) if tag isa AbstractString],
    )

    runtime_state = deepcopy(capsule["state"]["behavior"])
    memory_ref = capsule["state"]["memory"]["snapshot"]
    if memory_ref !== nothing
        memory_uri = String(memory_ref["uri"])
        basename(memory_uri) == memory_uri && memory_uri ∉ (".", "..") ||
            throw(ArgumentError("Capsule memory artifact URI must be a sibling filename"))
        memory_path = joinpath(dirname(abspath(path)), memory_uri)
        isfile(memory_path) || throw(ArgumentError("Capsule memory artifact is missing: $(memory_ref["uri"])"))
        actual_hash = bytes2hex(sha256(read(memory_path)))
        lowercase(actual_hash) == lowercase(String(memory_ref["sha256"])) ||
            throw(ArgumentError("Capsule memory artifact SHA-256 mismatch"))
        memory_snapshot = _materialize_json(JSON3.read(read(memory_path, String)))
        memory_snapshot isa AbstractDict || throw(ArgumentError("Capsule memory artifact must contain a JSON object"))
        engine.memory_system.agent_store[name] = memory_snapshot
    end

    backend = deepcopy(capsule["runtime"]["backend"])
    for secret in capsule["secrets"]
        secret_name = String(secret["name"])
        resolved = secret_resolver(secret_name, String(secret["secret_ref"]))
        resolved === nothing || (backend["api_key"] = String(resolved))
    end
    engine.capsule_backends[name] = backend

    # Contracts can be approved for a host adapter after import. The callback receives
    # declarations only; this module does not eval or load capsule-supplied code.
    authorized = [tool for tool in capsule["tools"] if authorize_tool(tool) === true]
    set_agent!(engine, name) || throw(ArgumentError("Unable to activate imported agent $name"))
    engine.agent_runtime_states[name] = runtime_state
    _restore_agent_runtime_state!(engine, runtime_state)
    _emit_telemetry!(engine.telemetry_sink, telemetry_event(
        "capsule_imported";
        agent_id=id, agent_name=name,
        state_snapshot=Dict("capsule_version" => capsule["capsule_version"], "source_schema_version" => mpf["source_schema_version"]),
    ))
    return Dict{String, Any}(
        "agent_id" => id,
        "agent_name" => name,
        "tool_contracts" => deepcopy(capsule["tools"]),
        "host_authorized_tool_contracts" => authorized,
        "surfaces" => deepcopy(capsule["surfaces"]),
    )
end
