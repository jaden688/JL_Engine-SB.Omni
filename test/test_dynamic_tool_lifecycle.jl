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
        Main._project_root[] = state_dir
        try
            result = withenv("SPARKBYTE_DISABLE_FORGE" => "false", "SPARKBYTE_STATE_DIR" => joinpath(state_dir, "data")) do
                Main.tool_forge_new_tool(Dict(
                    "name" => name,
                    "code" => code,
                    "description" => "isolated recovery fixture",
                    "parameters" => parameters,
                ))
            end
            haskey(result, "error") && @show result
            @test !haskey(result, "error")
            @test haskey(Main.TOOL_MAP, name)
            @test Base.invokelatest(() -> Main.TOOL_MAP[name](Dict("value" => 41)))["result"] == 42
            @test isfile(joinpath(state_dir, "data", "dynamic_tools.jl"))
            @test isfile(joinpath(state_dir, "data", "dynamic_tools_registry.json"))
            registry = JSON.parsefile(joinpath(state_dir, "data", "dynamic_tools_registry.json"))
            receipt = only(filter(entry -> get(entry, "name", "") == name, registry))
            @test receipt["version"] == "1.0.0"
            @test receipt["permission_requirements"] == ["host-code-execution"]
            @test receipt["provenance"]["source"] == "runtime_forge"
            @test receipt["test_receipt"]["status"] == "passed"
            @test occursin(r"^[a-f0-9]{64}$", receipt["source_sha256"])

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
            delete!(Main.TOOL_MAP, name)
            filter!(schema -> get(schema, "name", "") != name, Main.DYNAMIC_SCHEMA)
        end
    end
end
