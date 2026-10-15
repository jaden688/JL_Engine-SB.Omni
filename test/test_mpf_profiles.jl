using Test
using JLEngine

@testset "versioned MPF profiles preserve complete agents" begin
    root = normpath(joinpath(@__DIR__, ".."))
    agents_dir = joinpath(root, "data", "agents")
    fixtures = [
        ("SparkByte", "sparkbyte", "SparkByte_Full.json"),
        ("Slappy", "slappy", "Slappy_Full.json"),
        ("Balthazar", "balthazar", "Balth.json"),
    ]

    for (name, agent_id, filename) in fixtures
        source_path = joinpath(agents_dir, filename)
        source_profile = load_agent_file(source_path)
        envelope = load_mpf_agent_profile(source_path)
        @test envelope["schema_version"] == MPF_RUNTIME_PROFILE_VERSION
        @test envelope["source_schema_version"] == "repository-profile/unversioned"
        @test envelope["profile"] == source_profile
        @test haskey(envelope["profile"], "identity")
        @test haskey(envelope["profile"], "behavior")
        @test haskey(envelope["profile"], "core_tools")
        @test haskey(envelope["profile"], "memory")
        @test haskey(envelope["profile"], "llm_profiles")

        capsule = build_agent_capsule(
            agent_id,
            name,
            envelope;
            backend=Dict("provider" => "openrouter", "model" => "operator-selected-model"),
            behavior=Dict("agent_id" => agent_id, "cell" => 10),
            memory_mode="HYBRID",
            surfaces=[Dict("protocol" => "http", "enabled" => false, "auth" => "operator-managed", "bind" => "127.0.0.1")],
        )
        decoded = decode_agent_capsule(encode_agent_capsule(capsule))
        @test decoded["agent"]["mpf"]["profile"] == source_profile
        @test decoded["agent"]["id"] == agent_id
        @test decoded["runtime"]["backend"]["provider"] == "openrouter"
        @test decoded["state"]["behavior"]["agent_id"] == agent_id
        @test length(decoded["tools"]) > 0
        @test all(tool["permissions"] == ["operator-approval-required"] for tool in decoded["tools"])
        @test all(tool["contract_status"] == "declaration-only-missing-io-schema" for tool in decoded["tools"])
        @test decoded["surfaces"][1]["enabled"] == false
    end

    @test_throws ArgumentError migrate_mpf_profile(Dict("schema_version" => "mpf-v5", "identity" => Dict()))
    @test_throws ArgumentError migrate_mpf_profile(Dict("schema_version" => "mpf-v6", "identity" => Dict()))
    legacy = Dict("identity" => Dict("name" => "legacy"), "custom_field" => Dict("kept" => true))
    migrated = migrate_mpf_profile(legacy)
    @test migrated["profile"] == legacy
    @test migrate_mpf_profile(migrated) == migrated
end
