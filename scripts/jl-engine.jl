using JLEngine

function parse_cli_args(args)
    values = Dict{String,String}()
    index = 1
    while index <= length(args)
        key = String(args[index])
        startswith(key, "--") || throw(ArgumentError("Unexpected argument: $key"))
        key in ("--agent", "--message", "--backend", "--telemetry") ||
            throw(ArgumentError("Unknown option: $key"))
        index < length(args) || throw(ArgumentError("Missing value for $key"))
        values[key] = String(args[index + 1])
        index += 2
    end
    haskey(values, "--message") || throw(ArgumentError("--message is required"))
    return values
end

function main(args=ARGS)
    options = parse_cli_args(args)
    root = normpath(joinpath(@__DIR__, ".."))
    JLEngine._load_env!(root)
    engine = JLEngineCore(EngineConfig(
        root_dir=root,
        master_file=joinpath("data", "JLframe_Engine_Framework.json"),
        behavior_states_file=joinpath("data", "behavior_states.json"),
        signal_lexicon_file=joinpath("data", "signal_lexicon.json"),
        mpf_registry_file=joinpath("data", "agents", "Agents.mpf.json"),
        agents_dir=joinpath("data", "agents"),
    ))
    telemetry_path = get(options, "--telemetry", joinpath(root, "data", "execution_events.jsonl"))
    store = open_telemetry_store(telemetry_path; install_shared=true)
    set_telemetry_sink!(engine, event -> append_telemetry_event!(store, event))
    agent = get(options, "--agent", engine.current_agent_name)
    backend = get(options, "--backend", nothing)
    result = invoke_agent!(engine, agent, options["--message"]; backend_id=backend)
    println(result["reply"])
    return 0
end

if abspath(PROGRAM_FILE) == @__FILE__
    try
        main()
    catch error
        println(stderr, "j-engine: ", sprint(showerror, error))
        exit(2)
    end
end
