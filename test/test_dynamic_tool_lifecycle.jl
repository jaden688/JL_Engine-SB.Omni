using Test
using UUIDs
using JSON

@testset "BYTE dynamic tool live registration and clean-process recovery" begin
    isdefined(Main, :tool_forge_new_tool) || error("BYTE Tools.jl must be loaded before this test")
    repo_root = normpath(joinpath(@__DIR__, ".."))
    name = "phase2_recovery_" * replace(string(uuid4()), "-" => "")
    code = "function tool_$(name)(args)\n    return Dict(\"result\" => get(args, \"value\", 0) + 1)\nend"
    parameters = Dict{String, Any}(
        "type" => "OBJECT",
        "properties" => Dict("value" => Dict("type" => "INTEGER")),
        "required" => ["value"],
    )

    mktempdir() do state_dir
        old_root = Main._project_root[]
        old_host = Main._HOST_TOOL_ALLOWLIST[]
        old_policies = deepcopy(Main._AGENT_TOOL_ALLOWLIST)
        old_approved = copy(Main._HOST_APPROVED_PRIVILEGED_TOOLS)
        Main._project_root[] = state_dir
        try
            result = withenv("SPARKBYTE_DISABLE_FORGE" => "false", "SPARKBYTE_STATE_DIR" => joinpath(state_dir, "data")) do
                Main.set_agent_tool_policy!("ForgeAgent", [name, "forge_new_tool"];
                    host_allowlist=[name, "forge_new_tool"],
                    approved_privileged=["forge_new_tool", "dynamic_tool_execution"])
                Main.dispatch("forge_new_tool", Dict(
                    "name" => name,
                    "code" => code,
                    "description" => "isolated recovery fixture",
                    "parameters" => parameters,
                ); agent="ForgeAgent")
            end
            haskey(result, "error") && @show result
            @test !haskey(result, "error")
            @test haskey(Main.TOOL_MAP, name)
            @test Main.dispatch(name, Dict("value" => 41); agent="ForgeAgent")["result"] == 42
            @test isfile(joinpath(state_dir, "data", "dynamic_tools.jl"))
            @test isfile(joinpath(state_dir, "data", "dynamic_tools_registry.json"))
            registry = JSON.parsefile(joinpath(state_dir, "data", "dynamic_tools_registry.json"))
            receipt = only(filter(entry -> get(entry, "name", "") == name, registry))
            @test receipt["version"] == "1.0.0"
            @test receipt["owner_agent"] == "ForgeAgent"
            @test receipt["allowed_agents"] == ["ForgeAgent"]
            @test receipt["permission_requirements"] == ["host-code-execution"]
            @test receipt["provenance"]["source"] == "runtime_forge"
            @test receipt["test_receipt"]["status"] == "passed"
            @test occursin(r"^[a-f0-9]{64}$", receipt["source_sha256"])

            withenv("SPARKBYTE_STATE_DIR" => joinpath(state_dir, "data")) do
                Main.set_agent_tool_policy!("OtherAgent", [name]; host_allowlist=[name], approved_privileged=["dynamic_tool_execution"])
                @test Main.dispatch(name, Dict("value" => 41); agent="OtherAgent")["code"] == "tool_permission_denied"
                @test Main.grant_dynamic_tool_access!(name, "OtherAgent"; approved_by="operator:test") == ["ForgeAgent", "OtherAgent"]
                @test Main.dispatch(name, Dict("value" => 41); agent="OtherAgent")["result"] == 42
            end

            child_script = joinpath(state_dir, "restore_tool.jl")
            script = join([
                "ENV[\"SPARKBYTE_STATE_DIR\"] = $(repr(joinpath(state_dir, "data")))",
                "include($(repr(joinpath(repo_root, "BYTE", "src", "Tools.jl"))))",
                "Base.invokelatest(() -> (Main._project_root[] = $(repr(state_dir))))",
                "Base.invokelatest(Main._load_dynamic_tools!, $(repr(state_dir)))",
                "value = Base.invokelatest(() -> Main.TOOL_MAP[$(repr(name))](Dict(\"value\" => 99)))",
                "@assert value[\"result\"] == 100",
                "println(\"FORGE_RECOVERY_OK\")",
            ], "\n")
            write(child_script, script)
            child_cmd = Cmd(vcat(Base.julia_cmd().exec, ["--startup-file=no", "--project=$repo_root", child_script]))
            recovered = read(child_cmd, String)
            @test occursin("FORGE_RECOVERY_OK", recovered)
        finally
            Main._project_root[] = old_root
            Main._HOST_TOOL_ALLOWLIST[] = old_host
            empty!(Main._AGENT_TOOL_ALLOWLIST)
            merge!(Main._AGENT_TOOL_ALLOWLIST, old_policies)
            empty!(Main._HOST_APPROVED_PRIVILEGED_TOOLS)
            union!(Main._HOST_APPROVED_PRIVILEGED_TOOLS, old_approved)
            delete!(Main.TOOL_MAP, name)
            filter!(schema -> get(schema, "name", "") != name, Main.DYNAMIC_SCHEMA)
        end
    end
end
