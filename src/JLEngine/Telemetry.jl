using Dates
using SHA
using UUIDs

const JL_TELEMETRY_SCHEMA = "jl-engine-event/v1"

mutable struct JLTelemetryStore
    path::String
    lock::ReentrantLock
end

const _SHARED_TELEMETRY_STORE = Ref{Union{Nothing,JLTelemetryStore}}(nothing)

function open_telemetry_store(path::AbstractString; install_shared::Bool=false)
    resolved = abspath(String(path))
    mkpath(dirname(resolved))
    open(resolved, "a") do io
        flush(io)
    end
    store = JLTelemetryStore(resolved, ReentrantLock())
    install_shared && (_SHARED_TELEMETRY_STORE[] = store)
    return store
end

function set_shared_telemetry_store!(store::Union{Nothing,JLTelemetryStore})
    _SHARED_TELEMETRY_STORE[] = store
    return store
end

function append_telemetry_event!(store::JLTelemetryStore, event::AbstractDict)
    data = Dict{String,Any}(string(k) => _materialize_json(v) for (k,v) in pairs(event))
    get(data, "schema", nothing) == JL_TELEMETRY_SCHEMA ||
        throw(ArgumentError("Shared telemetry event must use schema $JL_TELEMETRY_SCHEMA"))
    get!(data, "event_id", string(uuid4()))
    get!(data, "timestamp_utc", string(Dates.now(Dates.UTC)))
    lock(store.lock) do
        open(store.path, "a") do io
            write(io, JSON3.write(data), '\n')
            flush(io)
        end
    end
    return data
end

function append_shared_telemetry_event!(event::AbstractDict)
    store = _SHARED_TELEMETRY_STORE[]
    store === nothing && return nothing
    return append_telemetry_event!(store, event)
end

function append_host_telemetry_event!(event_name::AbstractString, data::AbstractDict)
    existing = get(data, "schema", nothing) == JL_TELEMETRY_SCHEMA ?
        Dict{String,Any}(string(k) => _materialize_json(v) for (k,v) in pairs(data)) :
        telemetry_event(event_name;
            agent_name=String(get(data, "agent", get(data, "agent_name", ""))),
            model=String(get(data, "model", "")),
            tool_id=String(get(data, "tool_id", get(data, "tool_name", ""))),
            result=get(data, "status", get(data, "result", nothing)),
            status=String(get(data, "status", "ok")))
    return append_shared_telemetry_event!(existing)
end

function read_telemetry_events(path::AbstractString; request_id=nothing, turn_id=nothing, agent_id=nothing, limit::Integer=100)
    limit >= 1 || throw(ArgumentError("Telemetry query limit must be positive"))
    resolved = abspath(String(path))
    isfile(resolved) || return Dict{String,Any}[]
    results = Dict{String,Any}[]
    for line in eachline(resolved)
        isempty(strip(line)) && continue
        event = try _materialize_json(JSON3.read(line)) catch; continue end
        event isa AbstractDict || continue
        request_id === nothing || get(event, "request_id", nothing) == String(request_id) || continue
        turn_id === nothing || get(event, "turn_id", nothing) == String(turn_id) || continue
        agent_id === nothing || get(event, "agent_id", nothing) == String(agent_id) || continue
        push!(results, Dict{String,Any}(string(k) => v for (k,v) in pairs(event)))
    end
    length(results) > limit && deleteat!(results, 1:(length(results) - Int(limit)))
    return results
end

function read_shared_telemetry_events(; request_id=nothing, turn_id=nothing, agent_id=nothing, limit::Integer=100)
    store = _SHARED_TELEMETRY_STORE[]
    store === nothing && return Dict{String,Any}[]
    return read_telemetry_events(store.path; request_id=request_id, turn_id=turn_id, agent_id=agent_id, limit=limit)
end

"""Create a redacted, versioned event envelope shared by engine and API surfaces."""
function telemetry_event(event::AbstractString;
        request_id=string(uuid4()), agent_id="", agent_name="", turn_id="",
        model="", tool_id="", arguments=nothing, result=nothing,
        duration_ms=nothing, state_snapshot=nothing, exception=nothing,
        source_sha="", operator_approval=nothing, status="ok")
    fingerprint = arguments === nothing ? nothing : bytes2hex(sha256(codeunits(JSON3.write(arguments))))
    safe_exception = exception === nothing ? nothing : first(replace(string(exception), r"(?i)(bearer\s+|api[_-]?key[=: ]+)[A-Za-z0-9._-]+" => s"\1[REDACTED]"), 500)
    resolved_agent_id = isempty(String(agent_id)) && !isempty(String(agent_name)) ?
        lowercase(replace(String(agent_name), r"[^A-Za-z0-9._-]" => "-")) : String(agent_id)
    return Dict{String, Any}(
        "schema" => JL_TELEMETRY_SCHEMA,
        "event_id" => string(uuid4()),
        "timestamp_utc" => string(Dates.now(Dates.UTC)),
        "event" => String(event),
        "request_id" => request_id === nothing ? nothing : String(request_id),
        "agent_id" => resolved_agent_id,
        "agent_name" => String(agent_name),
        "turn_id" => String(turn_id),
        "model" => String(model),
        "tool_id" => String(tool_id),
        "arguments_fingerprint" => fingerprint,
        "result_summary" => result === nothing ? nothing : first(string(result), 500),
        "duration_ms" => duration_ms === nothing ? nothing : Float64(duration_ms),
        "state_snapshot" => state_snapshot === nothing ? nothing : _materialize_json(state_snapshot),
        "exception" => safe_exception,
        "source_sha" => String(source_sha),
        "operator_approval" => operator_approval === nothing ? nothing : _materialize_json(operator_approval),
        "status" => string(status),
    )
end

function _emit_telemetry!(sink, event::AbstractDict)
    sink === nothing && return
    try
        sink(Dict{String, Any}(string(k) => v for (k,v) in pairs(event)))
    catch
        # Telemetry sinks must not break an agent turn.
    end
    return
end
