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

    v5_profile = Dict{String, Any}(
        "schema_version" => "mpf-v5",
        "name" => "Schema Compatible",
        "kind" => "personality",
        "identity" => Dict("name" => "Schema Compatible", "role" => "test"),
        "unknown_extension" => Dict("nested" => [1, "keep", true]),
    )
    v5_envelope = migrate_mpf_profile(v5_profile)
    @test v5_envelope["source_schema_version"] == "mpf-v5"
    @test v5_envelope["profile"] == v5_profile
    @test restore_mpf_source_profile(v5_envelope) == v5_profile
    @test_throws ArgumentError migrate_mpf_profile(merge(copy(v5_profile), Dict("kind" => "unknown")))

    v6_example_shape = Dict{String, Any}(
        "schema_version" => "mpf-v6",
        "identity" => Dict("name" => "SparkByte", "role" => "assistant"),
        "behavior" => Dict("core_directives" => ["help"]),
    )
    v6_error = try
        migrate_mpf_profile(v6_example_shape)
        ""
    catch error
        sprint(showerror, error)
    end
    @test occursin("published v6 schema declares mpf-v5", v6_error)
    @test_throws ArgumentError restore_mpf_source_profile(Dict(
        "schema_version" => MPF_RUNTIME_PROFILE_VERSION,
        "source_schema_version" => "mpf-v6",
        "profile" => v6_example_shape,
    ))
    legacy = Dict("identity" => Dict("name" => "legacy"), "custom_field" => Dict("kept" => true))
    migrated = migrate_mpf_profile(legacy)
    @test migrated["profile"] == legacy
    @test restore_mpf_source_profile(migrated) == legacy
    @test migrate_mpf_profile(migrated) == migrated
end
