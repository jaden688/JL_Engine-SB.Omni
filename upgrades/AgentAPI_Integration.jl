# Safe, explicit integration helper. This file never edits src/App.jl or any other file.
# Load upgrades/AgentAPI.jl, then call start_configured_agent_apis! from host code
# after supplying an authorized token resolver and MPF endpoint ports.
include(joinpath(@__DIR__, "AgentAPI.jl"))

function start_configured_agent_apis!(engine::JLEngine.JLEngineCore, agent_names;
        token_resolver, ports=Dict{String, Int}(), allow_remote::Bool=false)
    servers = JLEngine.AgentAPIServer[]
    try
        for name in agent_names
            # agent_api_config loads each named profile itself; only launch entries whose
            # own MPF configuration declares hosted_api.enabled=true.
            config = JLEngine.agent_api_config(engine, String(name);
                token_resolver=token_resolver,
                port=get(ports, String(name), nothing),
                allow_remote=allow_remote)
            push!(servers, JLEngine.start_agent_api!(engine, config))
        end
        return servers
    catch
        foreach(JLEngine.close_agent_api!, reverse(servers))
        rethrow()
    end
end
