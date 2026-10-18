using Test
using JSON
using JLEngine

@testset "MPF tool authorization is enforced at dispatch" begin
    isdefined(Main, :dispatch) || error("BYTE Tools.jl must be loaded before this test")
    names = ["phase3_private_probe", "phase3_dynamic_probe"]
    prior_host = Main._HOST_TOOL_ALLOWLIST[]
    prior_policies = deepcopy(Main._AGENT_TOOL_ALLOWLIST)
    prior_approved = copy(Main._HOST_APPROVED_PRIVILEGED_TOOLS)
    mktempdir() do temp_dir
        withenv("SPARKBYTE_STATE_DIR" => joinpath(temp_dir, "data")) do
            try
                root = normpath(joinpath(@__DIR__, ".."))
                config = EngineConfig(
                    root_dir=root,
                    master_file=joinpath("data", "JLframe_Engine_Framework.json"),
                    behavior_states_file=joinpath("data", "behavior_states.json"),
                    signal_lexicon_file=joinpath("data", "signal_lexicon.json"),
                    mpf_registry_file=joinpath("data", "agents", "Agents.mpf.json"),
                    agents_dir=joinpath("data", "agents"),
                )
                engine = JLEngineCore(config)
                engine.capsule_agent_data["SparkByte"] = Dict{String,Any}(
                    "extensions" => Dict("jl_engine" => Dict("permissions" => Dict("tools" => Dict(
                        "allow" => names, "deny" => [names[2]],
                    )))),
                )
                withenv("SPARKBYTE_TOOL_ALLOWLIST" => join(names, ",")) do
                    configured = Main.configure_agent_tool_policies!(engine)
                    @test configured["SparkByte"] == Set([names[1]])
                    @test isempty(configured["Slappy"])
                end

                Main.TOOL_MAP[names[1]] = args -> Dict("value" => get(args, "value", 0))
                Main.TOOL_MAP[names[2]] = args -> Dict("value" => get(args, "value", 0) + 1)
                push!(Main.DYNAMIC_SCHEMA, Dict{String,Any}(
                    "name" => names[2], "owner_agent" => "AgentA", "allowed_agents" => ["AgentA"],
                    "parameters" => Dict("type" => "OBJECT"),
                ))
                Main.set_agent_tool_policy!("AgentA", names; host_allowlist=names, approved_privileged=["dynamic_tool_execution"])
                Main.set_agent_tool_policy!("AgentB", [names[2]]; host_allowlist=names, approved_privileged=["dynamic_tool_execution"])

                @test Main.dispatch(names[1], Dict("value" => 7); agent="AgentA")["value"] == 7
                denied = Main.dispatch(names[1], Dict("value" => 8); agent="AgentB")
                @test denied["code"] == "tool_permission_denied"
                @test occursin("MPF policy denies", denied["error"])

                @test Main.dispatch(names[2], Dict("value" => 10); agent="AgentA")["value"] == 11
                forged_denial = Main.dispatch(names[2], Dict("value" => 10); agent="AgentB")
                @test forged_denial["code"] == "tool_permission_denied"
                @test occursin("not granted", forged_denial["error"])

                registry_path = Main._runtime_state_path("dynamic_tools_registry.json")
                write(registry_path, JSON.json([Dict(
                    "name" => names[2], "owner_agent" => "AgentA", "allowed_agents" => ["AgentA"],
                )]))
                @test_throws ArgumentError Main.grant_dynamic_tool_access!(names[2], "AgentB"; approved_by=" ")
                @test Main.grant_dynamic_tool_access!(names[2], "AgentB"; approved_by="operator:test") == ["AgentA", "AgentB"]
                @test Main.dispatch(names[2], Dict("value" => 10); agent="AgentB")["value"] == 11

                Main._HOST_TOOL_ALLOWLIST[] = Set([names[2]])
                host_denial = Main.dispatch(names[1], Dict("value" => 1); agent="AgentA")
                @test occursin("Host policy denies", host_denial["error"])
            finally
                Main._HOST_TOOL_ALLOWLIST[] = prior_host
                empty!(Main._AGENT_TOOL_ALLOWLIST)
                merge!(Main._AGENT_TOOL_ALLOWLIST, prior_policies)
                empty!(Main._HOST_APPROVED_PRIVILEGED_TOOLS)
                union!(Main._HOST_APPROVED_PRIVILEGED_TOOLS, prior_approved)
                foreach(name -> delete!(Main.TOOL_MAP, name), names)
                filter!(entry -> !(get(entry, "name", "") in names), Main.DYNAMIC_SCHEMA)
            end
        end
    end
end
