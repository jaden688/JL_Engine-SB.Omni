using Test
using JLEngine

@testset "Canonical serialized invocation contract and CLI" begin
    root = normpath(joinpath(@__DIR__, ".."))
    config = EngineConfig(
        root_dir=root,
        master_file=joinpath("data", "JLframe_Engine_Framework.json"),
        behavior_states_file=joinpath("data", "behavior_states.json"),
        signal_lexicon_file=joinpath("data", "signal_lexicon.json"),
        mpf_registry_file=joinpath("data", "agents", "Agents.mpf.json"),
        agents_dir=joinpath("data", "agents"),
    )
    engine = JLEngineCore(config)
    spark = Ref{Any}()
    slappy = Ref{Any}()
    @sync begin
        @async spark[] = invoke_agent!(engine, "SparkByte", "shared invocation A"; backend_id="noop-stub", request_id="req-a", turn_id="turn-a")
        @async slappy[] = invoke_agent!(engine, "Slappy", "shared invocation B"; backend_id="noop-stub", request_id="req-b", turn_id="turn-b")
    end
    @test spark[]["reply"] == "shared invocation A"
    @test slappy[]["reply"] == "shared invocation B"
    @test length(engine.memory_system.agent_store["SparkByte"]["recent_interactions"]) == 1
    @test length(engine.memory_system.agent_store["Slappy"]["recent_interactions"]) == 1
    @test_throws ArgumentError invoke_agent!(engine, "Missing Agent", "must fail before fallback"; backend_id="noop-stub")

    isdefined(Main, :_run_task) || include(joinpath(root, "a2a_server.jl"))
    captured = Dict{String,Any}[]
    engine.capsule_backends["Slappy"] = Dict("provider" => "noop", "model" => "noop-stub")
    set_telemetry_sink!(engine, event -> push!(captured, event))
    a2a_result, _ = Main._run_task("a2a-turn-1", "shared A2A invocation" , nothing, Ref(engine); agent_name="Slappy")
    @test a2a_result["text"] == "shared A2A invocation"
    @test any(event -> event["event"] == "backend_request_completed" && event["request_id"] == "a2a-turn-1" && event["agent_name"] == "Slappy", captured)

    mktempdir() do temp_dir
        script = joinpath(root, "scripts", "jl-engine.jl")
        cli = Cmd(vcat(Base.julia_cmd().exec, [
            "--startup-file=no", "--project=$root", script,
            "--agent", "SparkByte", "--backend", "noop-stub", "--message", "cli invocation",
            "--telemetry", joinpath(temp_dir, "cli-events.jsonl"),
        ]))
        output = read(cli, String)
        @test strip(output) == "cli invocation"
        @test isfile(joinpath(temp_dir, "cli-events.jsonl"))
    end
end
