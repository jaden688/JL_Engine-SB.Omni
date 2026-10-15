using JLEngine
using JSON
using UUIDs

_capsule_test_engine(root) = JLEngineCore(EngineConfig(
    root_dir=root,
    master_file=joinpath("data", "JLframe_Engine_Framework.json"),
    behavior_states_file=joinpath("data", "behavior_states.json"),
    signal_lexicon_file=joinpath("data", "signal_lexicon.json"),
    mpf_registry_file=joinpath("data", "agents", "Agents.mpf.json"),
    agents_dir=joinpath("data", "agents"),
))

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

@testset "MPF capsule filesystem lifecycle and clean-process restore" begin
    root = normpath(joinpath(@__DIR__, ".."))
    source = _capsule_test_engine(root)
    set_agent!(source, "SparkByte")
    source.capsule_backends["SparkByte"] = Dict("provider" => "noop", "model" => "noop-stub")
    record_turn!(source, "before export", "memory continuity marker")
    snapshot_before = deepcopy(source.memory_system.agent_store["SparkByte"])

    mktempdir() do dir
        capsule_path = joinpath(dir, "sparkbyte-$(uuid4()).json")
        export_agent_capsule(
            source,
            capsule_path;
            secrets=[Dict("name" => "OPENROUTER_API_KEY", "secret_ref" => "env:OPENROUTER_API_KEY")],
        )
        capsule_text = read(capsule_path, String)
        @test !occursin("host-only-secret-value", capsule_text)
        @test isfile(capsule_path * ".memory.json")

        restored = _capsule_test_engine(root)
        resolved_references = String[]
        report = restore_agent_capsule!(
            restored,
            capsule_path;
            secret_resolver=(name, reference) -> (push!(resolved_references, reference); "host-only-secret-value"),
        )
        @test report["agent_id"] == "sparkbyte"
        @test restored.current_agent_data["identity"]["name"] == "SparkByte"
        @test restored.memory_system.agent_store["SparkByte"] == snapshot_before
        @test resolved_references == ["env:OPENROUTER_API_KEY"]
        @test restored.capsule_backends["SparkByte"]["api_key"] == "host-only-secret-value"
        result = run_turn!(restored, "restored process invocation")
        @test result["ok"]
        @test result["reply"] == "restored process invocation"

        # A second Julia process proves that activation does not depend on source-process state.
        julia = Base.julia_cmd()
        child_script = joinpath(dir, "capsule_child.jl")
        code = join([
            "using JLEngine",
            "root = $(repr(root))",
            "cap = $(repr(capsule_path))",
            "engine = JLEngineCore(EngineConfig(root_dir=root, master_file=joinpath(\"data\", \"JLframe_Engine_Framework.json\"), behavior_states_file=joinpath(\"data\", \"behavior_states.json\"), signal_lexicon_file=joinpath(\"data\", \"signal_lexicon.json\"), mpf_registry_file=joinpath(\"data\", \"agents\", \"Agents.mpf.json\"), agents_dir=joinpath(\"data\", \"agents\")))",
            "restore_agent_capsule!(engine, cap)",
            "result = run_turn!(engine, \"child process invocation\")",
            "@assert result[\"ok\"]",
            "@assert length(engine.memory_system.agent_store[\"SparkByte\"][\"recent_interactions\"]) >= 2",
            "println(\"CAPSULE_CHILD_OK \" * result[\"reply\"])",
        ], "\n")
        write(child_script, code)
        child_cmd = Cmd(vcat(julia.exec, ["--startup-file=no", "--project=$root", child_script]))
        child_output = read(child_cmd, String)
        @test occursin("CAPSULE_CHILD_OK child process invocation", child_output)
    end
end
