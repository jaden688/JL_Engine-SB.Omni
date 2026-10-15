using Dates
using SHA
using UUIDs

const JL_TELEMETRY_SCHEMA = "jl-engine-event/v1"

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
