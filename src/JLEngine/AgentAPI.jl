using UUIDs

Base.@kwdef struct AgentAPIConfig
    agent_id::String
    agent_name::String
    host::String = "127.0.0.1"
    port::Int = 0
    token::String
    scopes::Vector{String} = ["turn"]
    allowed_ips::Vector{String} = ["127.0.0.1", "::1"]
    allow_remote::Bool = false
    backend_id::Union{Nothing, String} = nothing
    backend_overrides::Dict{String, Any} = Dict{String, Any}()
    tool_permissions::Dict{String, Vector{String}} = Dict{String, Vector{String}}()
end

mutable struct AgentAPIServer
    config::AgentAPIConfig
    engine::JLEngineCore
    server::Any
    turn_lock::ReentrantLock
    event_lock::ReentrantLock
    events::Vector{Dict{String, Any}}
    stopped::Bool
end

function AgentAPIConfig(agent_id::AbstractString, agent_name::AbstractString;
        token::AbstractString, kwargs...)
    return AgentAPIConfig(; agent_id=String(agent_id), agent_name=String(agent_name), token=String(token), kwargs...)
end

function agent_api_config(engine::JLEngineCore, agent_name::AbstractString;
        token_resolver, port=nothing, allow_remote::Bool=false)
    profile = get(engine.capsule_agent_data, String(agent_name), nothing)
    profile === nothing && begin
        registry = get(engine.mpf_profiles, String(agent_name), nothing)
        registry === nothing && throw(ArgumentError("Unknown MPF agent: $agent_name"))
        path = resolve_path(engine.config.root_dir, joinpath(engine.config.agents_dir, registry.agent_file))
        profile = isfile(path) ? load_agent_file(path) : Dict{String, Any}()
    end
    api = get(profile, "hosted_api", get(profile, "api", Dict{String, Any}()))
    api isa AbstractDict || throw(ArgumentError("MPF API configuration must be an object"))
    enabled = get(api, "enabled", false) === true
    enabled || throw(ArgumentError("MPF API surface is not enabled for $agent_name"))
    token = token_resolver(String(agent_name), api)
    token isa AbstractString && !isempty(token) || throw(ArgumentError("Host token resolver did not provide an API token"))
    host = String(get(api, "host", "127.0.0.1"))
    port_value = port === nothing ? Int(get(api, "port", 0)) : Int(port)
    scopes_raw = get(api, "scopes", ["turn"])
    scopes = scopes_raw isa AbstractVector ? String[String(x) for x in scopes_raw if x isa AbstractString] : ["turn"]
    ips_raw = get(api, "allowed_ips", ["127.0.0.1", "::1"])
    allowed_ips = ips_raw isa AbstractVector ? String[String(x) for x in ips_raw if x isa AbstractString] : String[]
    overrides_raw = get(api, "backend_overrides", Dict{String, Any}())
    overrides = overrides_raw isa AbstractDict ? Dict{String, Any}(string(k) => v for (k,v) in pairs(overrides_raw)) : Dict{String, Any}()
    return AgentAPIConfig(
        lowercase(replace(String(agent_name), r"[^a-zA-Z0-9._-]" => "-")),
        String(agent_name);
        host=host,
        port=port_value,
        token=String(token),
        scopes=scopes,
        allowed_ips=allowed_ips,
        allow_remote=allow_remote,
        backend_id=get(api, "backend_id", nothing),
        backend_overrides=overrides,
    )
end

function _api_constant_time_equal(a::AbstractString, b::AbstractString)
    aa, bb = codeunits(a), codeunits(b)
    length(aa) == length(bb) || return false
    diff = UInt8(0)
    for index in eachindex(aa, bb)
        diff |= xor(aa[index], bb[index])
    end
    return diff == 0
end

function _api_json(status::Integer, body::AbstractDict; headers=Pair{String, String}[])
    return HTTP.Response(status, vcat(["Content-Type" => "application/json", "Cache-Control" => "no-store"], headers), JSON3.write(body))
end

function _api_event!(api::AgentAPIServer, event::AbstractString; fields...)
    event_record = telemetry_event(
        event;
        request_id=get(fields, :request_id, nothing),
        agent_id=api.config.agent_id,
        agent_name=api.config.agent_name,
        turn_id=get(fields, :turn_id, ""),
        status=get(fields, :status, "ok"),
    )
    lock(api.event_lock) do
        push!(api.events, event_record)
        length(api.events) > 500 && deleteat!(api.events, 1:(length(api.events) - 500))
    end
    return
end

function _agent_api_handler(api::AgentAPIServer, request::HTTP.Request)
    path = split(String(request.target), '?'; limit=2)[1]
    events_path = "/v1/agents/$(api.config.agent_id)/events"
    if request.method == "GET" && path == "/health"
        return _api_json(200, Dict("ok" => true, "status" => "healthy", "agent_id" => api.config.agent_id))
    elseif request.method == "GET" && path == "/.well-known/agents.json"
        return _api_json(200, Dict("agents" => [Dict("id" => api.config.agent_id, "name" => api.config.agent_name, "endpoint" => "/v1/agents/$(api.config.agent_id)/turn")]))
    elseif request.method == "GET" && path == events_path
        request_id = string(uuid4())
        client_ip = string(get(request.context, :ip, ""))
        remote_bind = !(api.config.host in ("127.0.0.1", "::1", "localhost"))
        remote_bind && !(client_ip in api.config.allowed_ips) &&
            return _api_json(403, Dict("ok" => false, "request_id" => request_id, "error" => Dict("code" => "ip_forbidden", "message" => "Client address is not allowed")))
        authorization = HTTP.header(request, "Authorization", "")
        startswith(authorization, "Bearer ") && _api_constant_time_equal(authorization[8:end], api.config.token) ||
            return _api_json(401, Dict("ok" => false, "request_id" => request_id, "error" => Dict("code" => "unauthorized", "message" => "A valid bearer token is required")), headers=["WWW-Authenticate" => "Bearer"])
        "events" in api.config.scopes ||
            return _api_json(403, Dict("ok" => false, "request_id" => request_id, "error" => Dict("code" => "scope_forbidden", "message" => "Token lacks the events scope")))
        events = read_shared_telemetry_events(; agent_id=api.config.agent_id, limit=100)
        return _api_json(200, Dict("ok" => true, "agent_id" => api.config.agent_id, "events" => events))
    end

    expected_path = "/v1/agents/$(api.config.agent_id)/turn"
    request.method == "POST" && path == expected_path ||
        return _api_json(404, Dict("ok" => false, "error" => Dict("code" => "route_not_found", "message" => "No matching agent route")))
    request_id = string(uuid4())
    client_ip = string(get(request.context, :ip, ""))
    remote_bind = !(api.config.host in ("127.0.0.1", "::1", "localhost"))
    if remote_bind && !(client_ip in api.config.allowed_ips)
        _api_event!(api, "api_request_rejected"; request_id=request_id, status=403)
        return _api_json(403, Dict("ok" => false, "request_id" => request_id, "error" => Dict("code" => "ip_forbidden", "message" => "Client address is not allowed")))
    end
    authorization = HTTP.header(request, "Authorization", "")
    startswith(authorization, "Bearer ") && _api_constant_time_equal(authorization[8:end], api.config.token) || begin
        _api_event!(api, "api_request_rejected"; request_id=request_id, status=401)
        return _api_json(401, Dict("ok" => false, "request_id" => request_id, "error" => Dict("code" => "unauthorized", "message" => "A valid bearer token is required")), headers=["WWW-Authenticate" => "Bearer"])
    end
    "turn" in api.config.scopes || return _api_json(403, Dict("ok" => false, "request_id" => request_id, "error" => Dict("code" => "scope_forbidden", "message" => "Token lacks the turn scope")))

    payload = try
        _materialize_json(JSON3.read(String(request.body)))
    catch
        _api_event!(api, "api_request_rejected"; request_id=request_id, status=400)
        return _api_json(400, Dict("ok" => false, "request_id" => request_id, "error" => Dict("code" => "invalid_json", "message" => "Request body must be valid JSON")))
    end
    message = payload isa AbstractDict ? get(payload, "message", nothing) : nothing
    message isa AbstractString && !isempty(strip(message)) ||
        return _api_json(422, Dict("ok" => false, "request_id" => request_id, "error" => Dict("code" => "message_required", "message" => "A non-empty message string is required")))
    ncodeunits(message) <= 32768 || return _api_json(413, Dict("ok" => false, "request_id" => request_id, "error" => Dict("code" => "message_too_large", "message" => "Message exceeds 32768 UTF-8 bytes")))

    turn_id = string(uuid4())
    _api_event!(api, "agent_turn_started"; request_id=request_id, turn_id=turn_id, status="started")
    try
        result = lock(api.turn_lock) do
            invoke_agent!(api.engine, api.config.agent_name, String(message);
                backend_id=api.config.backend_id,
                backend_overrides=api.config.backend_overrides,
                request_id=request_id,
                turn_id=turn_id)
        end
        _api_event!(api, "agent_turn_completed"; request_id=request_id, turn_id=turn_id, status="ok")
        telemetry = get(result, "telemetry", Dict{String, Any}())
        return _api_json(200, Dict(
            "ok" => true,
            "request_id" => request_id,
            "turn_id" => turn_id,
            "agent_id" => api.config.agent_id,
            "agent" => api.config.agent_name,
            "reply" => get(result, "reply", ""),
            "behavior" => get(get(telemetry, "behavior_state", Dict{String, Any}()), "name", nothing),
            "drift_pressure" => get(get(telemetry, "drift", Dict{String, Any}()), "pressure", nothing),
        ))
    catch error
        _api_event!(api, "agent_turn_failed"; request_id=request_id, turn_id=turn_id, status="error")
        return _api_json(500, Dict("ok" => false, "request_id" => request_id, "error" => Dict("code" => "agent_turn_failed", "message" => "Agent turn failed")))
    end
end

function start_agent_api!(engine::JLEngineCore, config::AgentAPIConfig)
    isempty(config.token) && throw(ArgumentError("Authenticated agent APIs require a non-empty bearer token"))
    config.port in 0:65535 || throw(ArgumentError("Agent API port must be between 0 and 65535"))
    is_loopback = config.host in ("127.0.0.1", "::1", "localhost")
    (!is_loopback && !config.allow_remote) && throw(ArgumentError("Non-loopback API binding requires explicit allow_remote=true"))
    (!is_loopback && isempty(config.allowed_ips)) && throw(ArgumentError("Remote API binding requires a non-empty allowed_ips list"))

    isolated = JLEngineCore(engine.config)
    if haskey(engine.capsule_agent_data, config.agent_name)
        isolated.capsule_agent_data[config.agent_name] = deepcopy(engine.capsule_agent_data[config.agent_name])
        isolated.mpf_profiles[config.agent_name] = engine.mpf_profiles[config.agent_name]
        haskey(engine.agent_runtime_states, config.agent_name) &&
            (isolated.agent_runtime_states[config.agent_name] = deepcopy(engine.agent_runtime_states[config.agent_name]))
        haskey(engine.memory_system.agent_store, config.agent_name) &&
            (isolated.memory_system.agent_store[config.agent_name] = deepcopy(engine.memory_system.agent_store[config.agent_name]))
        haskey(engine.capsule_backends, config.agent_name) &&
            (isolated.capsule_backends[config.agent_name] = deepcopy(engine.capsule_backends[config.agent_name]))
    end
    set_agent!(isolated, config.agent_name) || throw(ArgumentError("Unknown MPF agent: $(config.agent_name)"))
    api = AgentAPIServer(config, isolated, nothing, ReentrantLock(), ReentrantLock(), Dict{String, Any}[], false)
    set_telemetry_sink!(isolated, event -> lock(api.event_lock) do
        push!(api.events, event)
        length(api.events) > 500 && deleteat!(api.events, 1:(length(api.events) - 500))
        append_shared_telemetry_event!(event)
    end)
    api.server = HTTP.serve!(request -> _agent_api_handler(api, request), config.host, config.port; verbose=false, listenany=true)
    return api
end

function start_agent_api!(engine::JLEngineCore, agent_name::AbstractString, config::AgentAPIConfig)
    String(agent_name) == config.agent_name || throw(ArgumentError("API config agent_name must match requested MPF agent"))
    return start_agent_api!(engine, config)
end

function close_agent_api!(api::AgentAPIServer)
    api.stopped && return false
    close(api.server)
    api.stopped = true
    return true
end

agent_api_port(api::AgentAPIServer) = Int(api.server.listener.addr.port)

