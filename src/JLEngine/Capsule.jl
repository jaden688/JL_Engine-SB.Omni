"""Version of the proposed JL Agent Application Capsule transport contract."""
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
