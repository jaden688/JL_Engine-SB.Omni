include(joinpath(@__DIR__, "..", "..", "src", "JLEngine.jl"))

backend = JLEngine.get_backend("ollama"; overrides=Dict("model" => get(ENV, "OLLAMA_MODEL", "qwen3.5:4b")))
reply, metadata = JLEngine.generate(
    backend,
    [Dict("role" => "user", "content" => "Reply with exactly: local model online.")];
    options=Dict("temperature" => 0.2, "max_tokens" => 32),
)
println("backend_type=", typeof(backend))
println("metadata=", metadata)
println("reply=", reply)
startswith(reply, "[ERROR:") && error("local Ollama backend did not return a model response")
