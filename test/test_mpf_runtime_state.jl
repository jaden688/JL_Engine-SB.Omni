using Test
using JLEngine

@testset "MPF state isolation across agent switches" begin
    root = normpath(joinpath(@__DIR__, ".."))
    engine = JLEngineCore(EngineConfig(
        root_dir=root,
        master_file=joinpath("data", "JLframe_Engine_Framework.json"),
        behavior_states_file=joinpath("data", "behavior_states.json"),
        signal_lexicon_file=joinpath("data", "signal_lexicon.json"),
        mpf_registry_file=joinpath("data", "agents", "Agents.mpf.json"),
        agents_dir=joinpath("data", "agents"),
    ))

    @test set_agent!(engine, "SparkByte")
    @test set_state_by_number!(engine.behavior_engine, 3)
    update_from_output!(engine.state_manager, "Great!", gait="trot")
    engine.rhythm_engine.momentum = 0.66
    engine.rhythm_engine.attractor = "trot"
    engine.current_gait = "sprint"
    engine.current_rhythm_mode = "trot"
    engine.stability_score = 0.23
    engine.emotional_aperture.current_emotion = "sparkbyte-emotion"
    engine.emotional_aperture.focus_level = 0.71
    engine.emotional_aperture.drift_bias = 0.18
    engine.agent_manager.dynamic_trait_weight = 0.82
    engine.agent_state["emotion"] = "sparkbyte-emotion"
    update_after_turn!(engine.memory_system, "SparkByte", "spark question", "spark reply", Dict{String, Any}())

    @test set_agent!(engine, "Slappy")
    @test current_state(engine.behavior_engine).number == 10
    @test export_snapshot(engine.state_manager)["turn_count"] == 0
    @test engine.rhythm_engine.momentum == 0.0
    @test engine.current_gait == "walk"
    @test engine.agent_state["emotion"] === nothing
    @test engine.emotional_aperture.focus_level == 0.0
    @test engine.emotional_aperture.drift_bias == 0.0
    @test engine.agent_manager.dynamic_trait_weight == 0.5

    @test set_state_by_number!(engine.behavior_engine, 8)
    update_from_output!(engine.state_manager, "Bad?", gait="idle")
    engine.rhythm_engine.momentum = -0.42
    engine.current_gait = "idle"
    engine.emotional_aperture.current_emotion = "slappy-emotion"
    engine.emotional_aperture.focus_level = 0.24
    engine.emotional_aperture.drift_bias = -0.12
    engine.agent_manager.dynamic_trait_weight = 0.31
    engine.agent_state["emotion"] = "slappy-emotion"
    update_after_turn!(engine.memory_system, "Slappy", "slap question", "slap reply", Dict{String, Any}())

    @test set_agent!(engine, "SparkByte")
    @test current_state(engine.behavior_engine).number == 3
    @test export_snapshot(engine.state_manager)["turn_count"] == 1
    @test engine.rhythm_engine.momentum == 0.66
    @test engine.current_gait == "sprint"
    @test engine.agent_state["emotion"] == "sparkbyte-emotion"
    @test engine.emotional_aperture.focus_level == 0.71
    @test engine.emotional_aperture.drift_bias == 0.18
    @test engine.agent_manager.dynamic_trait_weight == 0.82
    @test length(get_context(engine.memory_system, "SparkByte")["agent_memory"]["recent_interactions"]) == 1

    @test set_agent!(engine, "Slappy")
    @test current_state(engine.behavior_engine).number == 8
    @test export_snapshot(engine.state_manager)["turn_count"] == 1
    @test engine.rhythm_engine.momentum == -0.42
    @test engine.current_gait == "idle"
    @test engine.agent_state["emotion"] == "slappy-emotion"
    @test engine.emotional_aperture.focus_level == 0.24
    @test engine.emotional_aperture.drift_bias == -0.12
    @test engine.agent_manager.dynamic_trait_weight == 0.31
    @test length(get_context(engine.memory_system, "Slappy")["agent_memory"]["recent_interactions"]) == 1
end





