include(joinpath(@__DIR__, "..", "..", "src", "JLEngine.jl"))

root = normpath(joinpath(@__DIR__, "..", ".."))
config = JLEngine.EngineConfig(
    root_dir=root,
    master_file=joinpath("data", "JLframe_Engine_Framework.json"),
    behavior_states_file=joinpath("data", "behavior_states.json"),
    mpf_registry_file=joinpath("data", "agents", "Agents.mpf.json"),
    agents_dir=joinpath("data", "agents"),
)
engine = JLEngine.JLEngineCore(config)
result = JLEngine.run_turn!(engine, "We have a local 4B model now. Give me one concise sentence about what this enables."; backend_id="ollama", backend_overrides=Dict("model" => get(ENV, "OLLAMA_MODEL", "qwen3.5:4b")))
println("ok=", result["ok"])
println("backend=", get(result["telemetry"]["backend_meta"], "provider", "unknown"))
println("model=", get(result["telemetry"]["backend_meta"], "model", "unknown"))
println("reply=", result["reply"])
startswith(result["reply"], "[ERROR:") && error("full JL Engine local turn failed")
