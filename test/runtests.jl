using Test

include(joinpath(@__DIR__, "..", "BYTE", "src", "Schema.jl"))
include(joinpath(@__DIR__, "..", "BYTE", "src", "Tools.jl"))

@testset "execute_code language handling" begin
    inferred = tool_execute_code(Dict(
        "code" => "import os\nprint('python:' + os.name)"
    ))
    @test !haskey(inferred, "error")
    @test inferred["language"] == "python"
    @test occursin("python:", inferred["stdout"])

    explicit = tool_execute_code(Dict(
        "language" => "python",
        "code" => "print('explicit-python')"
    ))
    @test !haskey(explicit, "error")
    @test explicit["language"] == "python"
    @test occursin("explicit-python", explicit["stdout"])

    rejected = tool_execute_code(Dict(
        "language" => "ruby",
        "code" => "puts 'nope'"
    ))
    @test occursin("Unsupported language", rejected["error"])
end

include("test_a2a_discovery.jl")
include("test_a2a_billing.jl")
include("test_a2a_protocol.jl")
include("test_split_weights.jl")
include("test_mpf_capsule.jl")
include("test_agent_api.jl")
include("test_telemetry.jl")
include("test_julian_adapter.jl")
include("test_dynamic_tool_lifecycle.jl")
include("test_agent_tool_authorization.jl")
include("test_invocation_contract.jl")
include("test_mpf_runtime_state.jl")
include("test_mpf_profiles.jl")
include("test_jl_native_ring.jl")
