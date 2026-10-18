# Compatibility entrypoint for the canonical Julia Agent API implementation.
# Authentication and lifecycle are implemented in src/JLEngine/AgentAPI.jl.
using JLEngine

"""Create and start an MPF-configured endpoint using an operator-owned token resolver."""
function start_mpf_agent_api!(engine::JLEngine.JLEngineCore, agent_name::AbstractString;
        token_resolver, port=nothing, allow_remote::Bool=false)
    config = JLEngine.agent_api_config(engine, agent_name;
        token_resolver=token_resolver, port=port, allow_remote=allow_remote)
    return JLEngine.start_agent_api!(engine, config)
end
