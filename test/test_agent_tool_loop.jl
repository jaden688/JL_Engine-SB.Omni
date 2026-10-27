using Test
using JLEngine

mutable struct ScriptedToolBackend <: JLEngine.AbstractBackend
    config::Dict{String,Any}
    responses::Vector{JLEngine.ChatResponse}
    requests::Vector{JLEngine.ChatRequest}
end

function JLEngine.chat_completion(backend::ScriptedToolBackend, request::JLEngine.ChatRequest)
    push!(backend.requests, request)
    return popfirst!(backend.responses)
end

@testset "A2A chat has a real tool-execution loop" begin
    @test "jina_fetch" in JLEngine._AGENT_TOOL_ALLOWLIST
    @test JLEngine._normalize_final_reply("{\"ok\":true,\"count\":4}\"") == "{\"ok\":true,\"count\":4}"
    @test JLEngine._normalize_final_reply("{\"ok\":true} trailing") == "{\"ok\":true} trailing"
    schema = JLEngine._normalize_tool_schema(Dict(
        "type" => "OBJECT",
        "properties" => Dict("url" => Dict("type" => "STRING"))
    ))
    @test schema["type"] == "object"
    @test schema["properties"]["url"]["type"] == "string"

    tool_call = Dict{String,Any}(
        "id" => "call_os_1",
        "type" => "function",
        "function" => Dict{String,Any}("name" => "get_os_info", "arguments" => "{}")
    )
    first_response = JLEngine.ChatResponse("", "", "mock-model", "mock", "tool_calls",
        JLEngine.TokenUsage(3, 2, 5, 0.0), Dict{String,Any}[tool_call], Dict{String,Any}())
    final_response = JLEngine.ChatResponse("OS details were retrieved.", "", "mock-model", "mock", "stop",
        JLEngine.TokenUsage(4, 3, 7, 0.0), Dict{String,Any}[], Dict{String,Any}())
    backend = ScriptedToolBackend(Dict{String,Any}("model"=>"mock-model", "provider"=>"mock"),
        [first_response, final_response], JLEngine.ChatRequest[])

    tools = Dict{String,Any}[Dict{String,Any}(
        "type"=>"function",
        "function"=>Dict{String,Any}(
            "name"=>"get_os_info",
            "description"=>"Read OS information",
            "parameters"=>Dict{String,Any}("type"=>"object", "properties"=>Dict{String,Any}())
        )
    )]
    reply, meta = JLEngine._run_agent_tool_loop(
        backend,
        [JLEngine.ChatMessage("user", "Get OS details")];
        tools=tools,
        agent_name="SparkByte",
        dispatch_fn=(name, args, agent) -> Dict{String,Any}("platform"=>"Linux", "agent"=>agent)
    )

    @test reply == "OS details were retrieved."
    @test meta["status"] == "ok"
    @test meta["tool_calls"][1]["tool"] == "get_os_info"
    @test meta["tool_calls"][1]["status"] == "success"
    @test meta["usage"]["total_tokens"] == 12
    @test length(backend.requests) == 2
    @test backend.requests[1].tools == tools
    @test backend.requests[2].messages[end].role == "tool"
    @test backend.requests[2].messages[end].tool_call_id == "call_os_1"

    # The last permitted tool round must still be followed by a final synthesis turn.
    limit_tool_call = Dict{String,Any}(
        "id" => "call_last_allowed",
        "type" => "function",
        "function" => Dict{String,Any}("name" => "get_os_info", "arguments" => "{}")
    )
    one_tool_round_backend = ScriptedToolBackend(
        Dict{String,Any}("model"=>"mock-model", "provider"=>"mock"),
        [
            JLEngine.ChatResponse("", "", "mock-model", "mock", "tool_calls",
                JLEngine.TokenUsage(2, 2, 4, 0.0), Dict{String,Any}[limit_tool_call], Dict{String,Any}()),
            JLEngine.ChatResponse("Final answer after the last tool call.", "", "mock-model", "mock", "stop",
                JLEngine.TokenUsage(3, 2, 5, 0.0), Dict{String,Any}[], Dict{String,Any}())
        ], JLEngine.ChatRequest[]
    )
    limited_reply, limited_meta = JLEngine._run_agent_tool_loop(
        one_tool_round_backend,
        [JLEngine.ChatMessage("user", "Use one tool and summarize")];
        tools=tools,
        max_rounds=1,
        dispatch_fn=(name, args, agent) -> Dict{String,Any}("platform"=>"Linux")
    )
    @test limited_reply == "Final answer after the last tool call."
    @test limited_meta["status"] == "ok"
    @test length(one_tool_round_backend.requests) == 2
    @test one_tool_round_backend.requests[1].tools == tools
    @test isempty(one_tool_round_backend.requests[2].tools)

    placeholder_backend = ScriptedToolBackend(
        Dict{String,Any}("model"=>"mock-model", "provider"=>"mock"),
        [JLEngine.ChatResponse("<list_tools/>", "", "mock-model", "mock", "stop",
            JLEngine.TokenUsage(1, 1, 2, 0.0), Dict{String,Any}[], Dict{String,Any}())],
        JLEngine.ChatRequest[]
    )
    bad_reply, bad_meta = JLEngine._run_agent_tool_loop(
        placeholder_backend, [JLEngine.ChatMessage("user", "Search the web")]; tools=tools)
    @test startswith(bad_reply, "[ERROR:")
    @test bad_meta["status"] == "error"
    @test bad_meta["error"] == "unresolved_tool_placeholder"
end


@testset "Provider tool-call responses tolerate null message content" begin
    call = Dict{String,Any}("id"=>"call_1", "type"=>"function",
        "function"=>Dict{String,Any}("name"=>"browse_url", "arguments"=>"{\"url\":\"https://example.com\"}"))
    text, reasoning, calls = JLEngine._chat_message_fields(Dict{String,Any}(
        "content"=>nothing, "reasoning"=>nothing, "tool_calls"=>Any[call]))
    @test text == ""
    @test reasoning == ""
    @test length(calls) == 1
    @test calls[1]["function"]["name"] == "browse_url"
end


@testset "BYTE tool completion accepts parsed JSON result objects" begin
    parsed_result = JLEngine.BYTE.JSON.parse(raw"""{"status":"ok","content":"playwright-result"}""")
    @test parsed_result isa AbstractDict
    @test applicable(JLEngine.BYTE._send_tool_done, nothing, "playwright_interact", parsed_result, 12)
end
