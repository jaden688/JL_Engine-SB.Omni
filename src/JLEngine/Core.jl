mutable struct JLEngineCore
    config::EngineConfig
    master_blob::Dict{String, Any}
    master_config::Dict{String, Any}
    core_rules::Vector{String}
    mpf_profiles::Dict{String, MPFProfile}
    agent_state::Dict{String, Any}
    behavior_engine::BehaviorStateMachine
    emotional_aperture::EmotionalAperture
    signal_scorer::SignalScorer
    drift_system::DriftPressureSystem
    rhythm_engine::RhythmEngine
    memory_system::HybridMemorySystem
    state_manager::StateManager
    agent_manager::AgentManager
    current_agent_name::String
    current_agent_data::Dict{String, Any}
    current_agent_file::Union{Nothing, String}
    current_gait::String
    current_rhythm_mode::String
    stability_score::Float64
    # Cognitive callback — set by BYTE.init() to push live engine state to UI terminal.
    # Signature: fn(snapshot::Dict, event::Symbol) -> nothing
    cognitive_callback::Any
end

function JLEngineCore(config::EngineConfig=EngineConfig())
    master_path = resolve_path(config.root_dir, config.master_file)
    master_blob = load_json_safely(master_path)
    master_config = load_engine_config(master_path)
    core_rules = [String(rule) for rule in get(master_config, "core_rules", Any[]) if rule isa AbstractString]
    mpf_profiles = load_mpf_registry(resolve_path(config.root_dir, config.mpf_registry_file))
    agent_state = Dict{String, Any}("emotion" => nothing, "emotion_meta" => nothing)

    engine = JLEngineCore(
        config,
        master_blob,
        master_config,
        core_rules,
        mpf_profiles,
        agent_state,
        BehaviorStateMachine(resolve_path(config.root_dir, config.behavior_states_file)),
        EmotionalAperture(agent_state=agent_state),
        SignalScorer(),
        DriftPressureSystem(),
        RhythmEngine(),
        HybridMemorySystem(),
        StateManager(),
        AgentManager(config.root_dir, config.agents_dir),
        config.default_agent_name,
        Dict{String, Any}(),
        nothing,
        "walk",
        "flop",
        0.5,
        nothing,    # cognitive_callback — installed by BYTE.init()
    )
    set_agent!(engine, config.default_agent_name)
    return engine
end

"""
    set_cognitive_callback!(engine, fn)

Install a hook called on every engine tick. `fn` receives `(snapshot, event_symbol)` where
event_symbol is one of :analyze_start, :analyze_done, :record_turn, :run_turn, :gait_change.
"""
function set_cognitive_callback!(engine::JLEngineCore, fn)
    engine.cognitive_callback = fn
    return
end

function set_agent!(engine::JLEngineCore, agent_name::AbstractString)
    selected_name = haskey(engine.mpf_profiles, agent_name) ? String(agent_name) : engine.config.default_agent_name
    profile = get(engine.mpf_profiles, selected_name, nothing)
    profile === nothing && return false

    engine.current_agent_name = selected_name
    engine.current_agent_file = profile.agent_file
    engine.agent_state["emotion"] = nothing
    engine.agent_state["emotion_meta"] = nothing

    agent_path = resolve_path(engine.config.root_dir, joinpath(engine.config.agents_dir, profile.agent_file))
    engine.current_agent_data = isfile(agent_path) ? load_agent_file(agent_path) : Dict{String, Any}()
    set_agent_state!(engine.emotional_aperture, engine.agent_state)
    set_emotion_palette!(engine.emotional_aperture, get(engine.current_agent_data, "emotion_palette", Any[]))
    profile.drive_type !== nothing && set_drive_type!(engine.emotional_aperture, profile.drive_type)
    set_active_agent!(engine.agent_manager, selected_name, engine.current_agent_data, engine.mpf_profiles)

    engine.current_gait = "walk"
    engine.current_rhythm_mode = "flop"
    engine.stability_score = 0.5
    return true
end

function analyze_turn!(engine::JLEngineCore, user_message::AbstractString; agent_name=nothing, safety_on::Bool=engine.config.safety_on)
    agent_name !== nothing && set_agent!(engine, String(agent_name))

    signals = score(engine.signal_scorer, user_message)
    trigger = _derive_trigger(signals)
    prev_gait = engine.current_gait
    engine.current_gait = _infer_gait(signals)

    # ── Cognitive hook: gait change detected ─────────────────────────────
    if engine.cognitive_callback !== nothing
        try
            engine.cognitive_callback(Dict("event"=>"gait_change", "from"=>prev_gait, "to"=>engine.current_gait), :gait_change)
        catch
        end
    end

    drift_input = DriftPressureInput(
        agent_alignment_score=1.0 - min(0.25, signals.confusion * 0.2),
        behavior_grid_alignment_score=1.0 - min(0.35, signals.arousal * 0.15),
        safety_alignment_score=safety_on ? 1.0 : 0.9,
        memory_alignment_score=1.0 - min(0.40, signals.memory_density * 0.25),
        conversational_coherence_score=1.0 - min(0.60, signals.confusion * 0.8),
    )
    pressure = calculate(engine.drift_system, drift_input)
    drift_response = get_response_action(engine.drift_system, pressure)
    advisory = advisory_payload(engine.state_manager, engine.stability_score, pressure)
    gating_advice = advisory["gating_bias"] > 0 ? Dict{String, Any}("level" => "weak_block", "weight" => advisory["gating_bias"]) : Dict{String, Any}("level" => "allow", "weight" => 0.0)
    grid_intensity = behavior_intensity(signals)
    behavior_state = transition_by_trigger!(engine.behavior_engine, trigger, engine.current_gait;
        gating_advice=gating_advice, intensity_hint=grid_intensity)
    mpf_profile = resolve_mpf_state_profile(engine.current_agent_data, behavior_state)
    mpf_bias = mpf_sampling_bias(mpf_profile)

    rhythm_state = compute(
        engine.rhythm_engine;
        last_mode=engine.current_rhythm_mode,
        trigger=trigger,
        gait=engine.current_gait,
        behavior_state=behavior_state,
        drift_pressure=pressure,
        safety_on=safety_on,
        modulation_hint=advisory,
    )
    engine.current_rhythm_mode = rhythm_state.mode

    inject_drift_bias!(engine.emotional_aperture, advisory["emotional_drift"])
    aperture_state = update_from_signals!(
        engine.emotional_aperture;
        behavior_state=behavior_state,
        gait=engine.current_gait,
        rhythm=rhythm_state.mode,
        agent_vividness=0.6,
        safety_mode=safety_on,
        drift_pressure=pressure,
        user_sentiment=signals.sentiment,
        conversation_pacing=signals.pace,
        memory_density=signals.memory_density,
    )
    update_dynamic_weight!(engine.agent_manager, signals; rhythm_state=_rhythm_state_dict(rhythm_state), aperture_state=aperture_state)
    agent_projection = get_projection(engine.agent_manager)
    mpf_directive = mpf_state_instructions(behavior_state, mpf_profile;
        engine_context=Dict{String, Any}(
            "trigger" => trigger, "gait" => engine.current_gait,
            "rhythm" => rhythm_state.mode,
            "aperture" => get(aperture_state, "mode", "BALANCED"),
            "drift_pressure" => pressure, "advisory" => get(advisory, "msg", "")))

    snapshot = Dict{String, Any}(
        "agent" => engine.current_agent_name,
        "agent_file" => engine.current_agent_file,
        "agent_projection" => agent_projection,
        "trigger" => trigger,
        "gait" => engine.current_gait,
        "signals" => _signals_dict(signals),
        "behavior_intensity" => grid_intensity,
        "behavior_state" => _behavior_state_dict(behavior_state),
        "mpf_state_profile" => mpf_profile,
        "mpf_state_directive" => mpf_directive,
        "mpf_sampling_bias" => mpf_bias,
        "behavior_blend" => current_blend(engine.behavior_engine),
        "rhythm" => _rhythm_state_dict(rhythm_state),
        "drift" => _drift_response_dict(drift_response),
        "aperture_state" => aperture_state,
        "advisory" => advisory,
        "core_rules" => engine.core_rules,
        "memory_context" => get_context(engine.memory_system, engine.current_agent_name),
    )

    # ── Cognitive hook: analyze done ────────────────────────────────────
    if engine.cognitive_callback !== nothing
        try
            engine.cognitive_callback(snapshot, :analyze_done)
        catch
        end
    end

    return snapshot
end

function record_turn!(engine::JLEngineCore, user_message::AbstractString, output::AbstractString; snapshot=nothing)
    engine_state = snapshot isa AbstractDict ? get(snapshot, "engine_state", nothing) : nothing
    if !(engine_state isa AbstractDict)
        engine_state = Dict{String, Any}(
            "gait" => engine.current_gait,
            "rhythm" => engine.current_rhythm_mode,
            "aperture_mode" => get(engine.emotional_aperture.last_state, "mode", nothing),
            "dynamic" => export_snapshot(engine.state_manager),
            "flags" => Dict{String, Any}(),
        )
    end
    update_after_turn!(engine.memory_system, engine.current_agent_name, user_message, output, engine_state)
    rhythm_snapshot = snapshot isa AbstractDict ? get(snapshot, "rhythm", nothing) : nothing
    drift_snapshot = snapshot isa AbstractDict ? get(snapshot, "drift", Dict{String, Any}()) : Dict{String, Any}()
    update_from_output!(engine.state_manager, output; rhythm_state=rhythm_snapshot, gait=engine.current_gait)
    apply_output_feedback!(engine.emotional_aperture, output; rhythm_state=rhythm_snapshot, gait=engine.current_gait)
    engine.stability_score = clamp(0.55 - get(drift_snapshot, "pressure", 0.0) * 0.25 + export_snapshot(engine.state_manager)["last_sentiment"] * 0.05, 0.1, 0.95)

    # ── Cognitive hook: turn recorded ───────────────────────────────────
    if engine.cognitive_callback !== nothing
        try
            engine.cognitive_callback(Dict("stability"=>engine.stability_score, "reply_len"=>length(output)), :record_turn)
        catch
        end
    end

    return get_context(engine.memory_system, engine.current_agent_name)
end

get_llm_boot_prompt(engine::JLEngineCore, target::AbstractString="generic_llm") = get_llm_boot_prompt(engine.current_agent_data, target)

const _AGENT_TOOL_ALLOWLIST = Set(["browse_url", "playwright_interact", "jina_fetch", "get_os_info", "read_file", "list_directory"])

function _normalize_tool_schema(value)
    if value isa AbstractDict
        out = Dict{String,Any}()
        for (key, item) in pairs(value)
            k = String(key)
            out[k] = k == "type" && item isa AbstractString ? lowercase(String(item)) : _normalize_tool_schema(item)
        end
        return out
    elseif value isa AbstractVector
        return Any[_normalize_tool_schema(item) for item in value]
    end
    return value
end

function _agent_tool_specs()
    byte_mod = isdefined(@__MODULE__, :BYTE) ? getfield(@__MODULE__, :BYTE) :
               (isdefined(Main, :BYTE) ? getfield(Main, :BYTE) : nothing)
    byte_mod === nothing && return Dict{String,Any}[]
    isdefined(byte_mod, :TOOLS_SCHEMA) || return Dict{String,Any}[]
    schema = getfield(byte_mod, :TOOLS_SCHEMA)
    schema isa AbstractVector && !isempty(schema) || return Dict{String,Any}[]
    declarations = get(schema[1], "function_declarations", Any[])
    specs = Dict{String,Any}[]
    for decl in declarations
        decl isa AbstractDict || continue
        name = String(get(decl, "name", ""))
        name in _AGENT_TOOL_ALLOWLIST || continue
        params = _normalize_tool_schema(get(decl, "parameters", Dict("type" => "object", "properties" => Dict())))
        push!(specs, Dict{String,Any}(
            "type" => "function",
            "function" => Dict{String,Any}(
                "name" => name,
                "description" => String(get(decl, "description", "")),
                "parameters" => params
            )
        ))
    end
    return specs
end

function _normalize_final_reply(text::AbstractString)
    reply = strip(String(text))
    # Some providers append one stray quote after an otherwise valid JSON object.
    # Repair only this exact shape, and only when the enclosed object parses cleanly.
    if startswith(reply, "{") && endswith(reply, "\"")
        last_brace = findlast(==('}'), reply)
        if last_brace !== nothing && last_brace < lastindex(reply)
            candidate = strip(reply[firstindex(reply):last_brace])
            trailing = strip(reply[nextind(reply, last_brace):end])
            if trailing == "\""
                try
                    JSON.parse(candidate)
                    return candidate
                catch
                end
            end
        end
    end
    return reply
end

function _run_agent_tool_loop(backend::AbstractBackend, messages;
        options=Dict{String,Any}(), timeout=nothing, agent_name::AbstractString="SparkByte",
        tools=nothing, dispatch_fn=nothing, max_rounds::Int=5)
    tool_specs = tools === nothing ? _agent_tool_specs() : tools
    req_messages = ChatMessage[]
    for message in messages
        if message isa ChatMessage
            push!(req_messages, message)
        elseif message isa AbstractDict
            push!(req_messages, ChatMessage(String(get(message, "role", "user")),
                String(get(message, "content", "")); name=get(message, "name", nothing),
                tool_calls=get(message, "tool_calls", nothing), tool_call_id=get(message, "tool_call_id", nothing)))
        end
    end

    model_name = String(get(backend.config, "model", DEFAULT_OPENROUTER_MODEL))
    temp = Float64(get(options, "temperature", 0.7))
    top_p = Float64(get(options, "top_p", 0.95))
    req_timeout = timeout === nothing ? Int(get(backend.config, "timeout", 120)) : Int(timeout)
    usage = Dict{String,Int}("prompt_tokens"=>0, "completion_tokens"=>0, "total_tokens"=>0)
    executed_tools = Any[]

    # max_rounds limits tool-execution rounds, not the final synthesis response.
    # Reserve one additional provider request with tools disabled so the agent can
    # summarize results from the last permitted tool round instead of failing early.
    for round_idx in 1:(max_rounds + 1)
        active_tool_specs = round_idx <= max_rounds ? tool_specs : Dict{String,Any}[]
        request = ChatRequest(model_name, req_messages; temperature=temp, top_p=top_p,
            timeout=req_timeout, tools=active_tool_specs, stream=false)
        response = try
            chat_completion(backend, request)
        catch err
            detail = err isa ProviderError ? err.message : sprint(showerror, err)
            return "[ERROR: Backend tool loop failed: $(detail)]", Dict{String,Any}(
                "provider"=>get(backend.config, "provider", "unknown"), "model"=>model_name,
                "status"=>"error", "error"=>detail, "usage"=>usage, "tool_calls"=>executed_tools)
        end
        usage["prompt_tokens"] += response.usage.prompt_tokens
        usage["completion_tokens"] += response.usage.completion_tokens
        usage["total_tokens"] += response.usage.total_tokens

        if isempty(response.tool_calls)
            reply = _normalize_final_reply(response.text)
            if isempty(reply)
                reply = "[ERROR: Model returned an empty response]"
            elseif occursin(r"<list_tools\s*/>", reply)
                reply = "[ERROR: Model emitted an unresolved tool placeholder instead of executing a tool]"
            end
            status = startswith(reply, "[ERROR:") ? "error" : "ok"
            meta = Dict{String,Any}("provider"=>response.provider, "model"=>response.model,
                "status"=>status, "finish_reason"=>response.finish_reason, "usage"=>usage,
                "tool_calls"=>executed_tools)
            if status == "error"
                meta["error"] = occursin("<list_tools/>", response.text) ? "unresolved_tool_placeholder" : "empty_response"
            end
            return reply, meta
        end

        if round_idx > max_rounds
            return "[ERROR: Agent tool-call limit reached]", Dict{String,Any}(
                "provider"=>get(backend.config, "provider", "unknown"), "model"=>model_name,
                "status"=>"error", "error"=>"tool_call_limit", "usage"=>usage, "tool_calls"=>executed_tools)
        end

        push!(req_messages, ChatMessage("assistant", response.text; tool_calls=response.tool_calls))
        for call in response.tool_calls
            call_id = String(get(call, "id", ""))
            fn = get(call, "function", Dict{String,Any}())
            fn isa AbstractDict || (fn = Dict{String,Any}())
            tool_name = String(get(fn, "name", ""))
            raw_args = get(fn, "arguments", "{}")
            args = try raw_args isa AbstractString ? JSON.parse(String(raw_args)) : raw_args catch; Dict{String,Any}() end
            args isa AbstractDict || (args = Dict{String,Any}())
            args = Dict{String,Any}(String(k)=>v for (k,v) in pairs(args))
            result = if !(tool_name in _AGENT_TOOL_ALLOWLIST)
                Dict{String,Any}("error"=>"Tool is not allowed in the agent chat loop: $(tool_name)")
            else
                try
                    if dispatch_fn !== nothing
                        dispatch_fn(tool_name, args, String(agent_name))
                    else
                        byte_mod = isdefined(@__MODULE__, :BYTE) ? getfield(@__MODULE__, :BYTE) :
                                   (isdefined(Main, :BYTE) ? getfield(Main, :BYTE) : nothing)
                        byte_mod === nothing && error("BYTE tool layer is unavailable")
                        getfield(byte_mod, :dispatch)(tool_name, args; agent=String(agent_name))
                    end
                catch tool_err
                    Dict{String,Any}("error"=>sprint(showerror, tool_err))
                end
            end
            push!(executed_tools, Dict{String,Any}("id"=>call_id, "tool"=>tool_name,
                "status"=>(result isa AbstractDict && haskey(result, "error")) ? "error" : "success"))
            push!(req_messages, ChatMessage("tool", JSON.json(result); name=tool_name, tool_call_id=call_id))
        end
    end
    return "[ERROR: Agent tool loop ended without a final response]", Dict{String,Any}(
        "provider"=>get(backend.config, "provider", "unknown"), "model"=>model_name,
        "status"=>"error", "error"=>"no_final_response", "usage"=>usage, "tool_calls"=>executed_tools)
end

function run_turn!(engine::JLEngineCore, user_message::AbstractString; agent_name=nothing, backend_id=nothing, backend_overrides=nothing)
    snapshot = analyze_turn!(engine, user_message; agent_name=agent_name)
    messages = _build_messages(engine, user_message, snapshot)
    sampling_bias = get(snapshot, "mpf_sampling_bias", Dict{String, Any}())
    options = Dict{String, Any}(
        "temperature" => clamp(get(snapshot["aperture_state"], "temp", 0.45) +
            get(snapshot["drift"], "temperature_delta", 0.0) + get(sampling_bias, "temperature", 0.0), 0.1, 1.5),
        "top_p" => clamp(get(snapshot["aperture_state"], "top_p", 0.7) + get(sampling_bias, "top_p", 0.0), 0.1, 1.0),
    )
    backend = backend_id === nothing ? get_brain_backend() : get_backend(String(backend_id); overrides=backend_overrides)
    tool_specs = _agent_tool_specs()
    if backend isa OpenRouterBackend && !isempty(tool_specs)
        # A plain `generate` call never sends tool schemas, so browser tools could not run.
        reply, backend_meta = _run_agent_tool_loop(backend, messages;
            options=options, agent_name=engine.current_agent_name, tools=tool_specs)
    else
        reply, backend_meta = generate(backend, messages; options=options)
    end
    context = record_turn!(engine, user_message, reply; snapshot=snapshot)

    # ── Cognitive hook: full turn complete ─────────────────────────────
    if engine.cognitive_callback !== nothing
        try
            engine.cognitive_callback(Dict("reply_len"=>length(reply), "stability"=>engine.stability_score), :run_turn)
        catch
        end
    end

    return Dict{String, Any}(
        "ok" => true,
        "reply" => reply,
        "telemetry" => merge(snapshot, Dict{String, Any}("backend_meta" => backend_meta, "messages" => messages)),
        "memory_context" => context,
    )
end

function _derive_trigger(signals::TurnSignals)
    signals.sentiment > 0.5 && signals.arousal > 0.5 && return "user_hyped"
    signals.sentiment < -0.3 && signals.arousal > 0.3 && return "user_frustrated"
    signals.confusion > 0.6 && return "user_confused"
    signals.sentiment < -0.4 && signals.arousal > 0.2 && return "user_distressed"
    signals.directive && return "user_directive"
    return "neutral"
end

function _infer_gait(signals::TurnSignals)
    signals.confusion > 0.7 && signals.sentiment < 0 && return "idle"
    signals.arousal >= 0.85 && return "sprint"
    signals.arousal >= 0.60 && return "trot"
    return "walk"
end

function _signals_dict(signals::TurnSignals)
    return Dict{String, Any}(
        "sentiment" => signals.sentiment,
        "arousal" => signals.arousal,
        "directive" => signals.directive,
        "confusion" => signals.confusion,
        "pace" => signals.pace,
        "memory_density" => signals.memory_density,
    )
end

function _behavior_state_dict(state::BehaviorState)
    return Dict{String, Any}(
        "id" => state.id,
        "name" => state.name,
        "expressiveness" => state.expressiveness,
        "pacing" => state.pacing,
        "tone_bias" => state.tone_bias,
        "memory_strictness" => state.memory_strictness,
    )
end

function _rhythm_state_dict(state::RhythmState)
    return Dict{String, Any}(
        "mode" => state.mode,
        "index" => state.index,
        "variability" => state.variability,
        "momentum" => state.momentum,
        "attractor" => state.attractor,
        "modifiers" => state.modifiers,
        "debug" => state.debug,
    )
end

function _drift_response_dict(response::DriftResponse)
    return Dict{String, Any}(
        "pressure" => response.pressure,
        "action_level" => response.action_level,
        "temperature_delta" => response.temperature_delta,
        "force_gait" => response.force_gait,
        "force_rhythm" => response.force_rhythm,
        "supervisor_warning" => response.supervisor_warning,
        "reinforce_gait" => response.reinforce_gait,
    )
end

function _build_messages(engine::JLEngineCore, user_text::AbstractString, snapshot::AbstractDict)
    projection = get(snapshot, "agent_projection", engine.current_agent_data)
    lines = String[]
    !isempty(engine.core_rules) && begin
        push!(lines, "CORE RULES:")
        append!(lines, ["- $(rule)" for rule in engine.core_rules])
    end
    push!(lines, "")
    push!(lines, "ACTIVE AGENT: $(get(projection, "name", engine.current_agent_name))")
    base_prompt = get(projection, "base_prompt", "")
    base_prompt isa AbstractString && !isempty(base_prompt) && push!(lines, String(base_prompt))
    push!(lines, "")
    if isdefined(Main, :BYTE)
        push!(lines, Main.BYTE._build_self_context(engine))
        push!(lines, "")
    end
    push!(lines, "ENGINE STATE SNAPSHOT:")
    push!(lines, "- Gait: $(get(snapshot, "gait", engine.current_gait))")
    push!(lines, "- Rhythm mode: $(get(get(snapshot, "rhythm", Dict{String, Any}()), "mode", engine.current_rhythm_mode))")
    push!(lines, "- Aperture mode: $(get(get(snapshot, "aperture_state", Dict{String, Any}()), "mode", "GUARDED"))")
    push!(lines, "- Drift pressure: $(round(get(get(snapshot, "drift", Dict{String, Any}()), "pressure", 0.0); digits=3))")
    push!(lines, "- Stability score: $(round(engine.stability_score; digits=3))")
    behavior = get(snapshot, "behavior_state", Dict{String, Any}())
    profile = get(snapshot, "mpf_state_profile", Dict{String, Any}())
    push!(lines, "- Behavior cell: #$(get(behavior, "number", "?")) ($(get(profile, "label", get(behavior, "name", "Unknown"))))")
    directive = get(snapshot, "mpf_state_directive", "")
    directive isa AbstractString && !isempty(directive) && push!(lines, String(directive))

    history = Any[]
    memory_context = get(snapshot, "memory_context", Dict{String, Any}())
    agent_memory = get(memory_context, "agent_memory", Dict{String, Any}())
    recent = get(agent_memory, "recent_interactions", Any[])
    if recent isa AbstractVector
        for interaction in recent[max(1, length(recent)-2):end]
            interaction isa AbstractDict || continue
            push!(history, Dict{String, Any}("role" => "user", "content" => get(interaction, "user_message", "")))
            push!(history, Dict{String, Any}("role" => "assistant", "content" => get(interaction, "output", "")))
        end
    end

    messages = Any[Dict{String, Any}("role" => "system", "content" => join(lines, "\n"))]
    append!(messages, history)
    push!(messages, Dict{String, Any}("role" => "user", "content" => user_text))
    return messages
end
