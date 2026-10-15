using JLEngine
using JSON

@testset "MPF agent capsule transport validation" begin
    profile = JSON.parse(read(joinpath(@__DIR__, "..", "schema", "transport", "sparkbyte-capsule.example.json"), String))
    @test isempty(validate_agent_capsule(profile))

    encoded = encode_agent_capsule(profile)
    decoded = decode_agent_capsule(encoded)
    @test isempty(validate_agent_capsule(decoded))
    @test decoded["agent"]["mpf"]["profile"]["operational_behavioral_traits"]["boundaries"] == ["Respect operator authorization"]
    @test decoded["runtime"]["backend"]["provider"] == "openrouter"
    @test decoded["state"]["behavior"]["agent_id"] == "sparkbyte"
    @test all(!get(surface, "enabled", false) for surface in decoded["surfaces"])

    invalid_version = deepcopy(profile)
    invalid_version["capsule_version"] = "jl-agent-capsule/v2"
    @test any(occursin("capsule_version", issue) for issue in validate_agent_capsule(invalid_version))

    secret_value = deepcopy(profile)
    secret_value["secrets"][1]["secret_ref"] = "sk-live-not-a-reference"
    @test any(occursin("secret_ref", issue) for issue in validate_agent_capsule(secret_value))

    wrong_backend = deepcopy(profile)
    delete!(wrong_backend["runtime"]["backend"], "model")
    @test any(occursin("backend.model", issue) for issue in validate_agent_capsule(wrong_backend))

    unsupported_source = deepcopy(profile)
    unsupported_source["agent"]["mpf"]["source_schema_version"] = "mpf-v6"
    @test any(occursin("source_schema_version", issue) for issue in validate_agent_capsule(unsupported_source))

    built = build_agent_capsule(
        "sparkbyte", "SparkByte", Dict("identity" => Dict("name" => "SparkByte"), "core_tools" => Dict("read_file" => Dict("enabled" => true)));
        backend=Dict("provider" => "openrouter", "model" => "operator-selected-model"),
        behavior=Dict("agent_id" => "sparkbyte", "cell" => 2),
        memory_mode="HYBRID",
        secrets=[Dict("name" => "OPENROUTER_API_KEY", "secret_ref" => "env:OPENROUTER_API_KEY")],
    )
    @test isempty(validate_agent_capsule(built))
    @test built["agent"]["mpf"]["profile"]["core_tools"]["read_file"]["enabled"]
    @test built["secrets"][1]["secret_ref"] == "env:OPENROUTER_API_KEY"

    invalid_artifact = deepcopy(profile)
    invalid_artifact["state"]["memory"]["snapshot"] = Dict("uri" => "memory/sparkbyte.json", "sha256" => "bad", "license" => "private")
    @test any(occursin("snapshot.sha256", issue) for issue in validate_agent_capsule(invalid_artifact))
end
