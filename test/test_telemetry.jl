using Test
using JLEngine
using JSON3

@testset "Versioned redacted telemetry envelope" begin
    event = telemetry_event(
        "tool_execution_completed";
        request_id="request-1",
        agent_id="sparkbyte",
        agent_name="SparkByte",
        turn_id="turn-1",
        model="noop-stub",
        tool_id="safe_echo",
        arguments=Dict("message" => "visible only as fingerprint", "token" => "secret-value"),
        duration_ms=3.5,
        state_snapshot=Dict("gait" => "walk"),
        exception="Authorization: Bearer abc.def.ghi",
        source_sha="abc123",
        operator_approval=Dict("approved" => true, "operator" => "test"),
    )
    @test event["schema"] == JL_TELEMETRY_SCHEMA
    @test event["request_id"] == "request-1"
    @test event["agent_id"] == "sparkbyte"
    @test event["turn_id"] == "turn-1"
    @test event["tool_id"] == "safe_echo"
    @test occursin(r"^[a-f0-9]{64}$", event["arguments_fingerprint"])
    @test !occursin("secret-value", JSON3.write(event))
    @test occursin("REDACTED", event["exception"])
    @test event["operator_approval"]["approved"]
end

if !isdefined(Main, :log_tool_call)
    include(joinpath(@__DIR__, "..", "BYTE", "src", "Telemetry.jl"))
end

@testset "BYTE tool traces share the envelope and omit raw arguments/results" begin
    mktempdir() do root
        Main.init_telemetry(root)
        try
            Main.log_tool_call("echo", Dict("token" => "VERY_PRIVATE_TOKEN", "message" => "PRIVATE_ARGUMENT"), 2; agent="SparkByte")
            Main.log_tool_result("echo", Dict("result" => "PRIVATE_RESULT"), 2; elapsed_ms=4, agent="SparkByte")
            rows = [JSON3.read(line) for line in eachline(joinpath(root, "full_telemetry.jsonl"))]
            tool_events = filter(row -> startswith(get(row, "event", ""), "tool_execution_"), rows)
            @test length(tool_events) == 2
            @test all(row["schema"] == JL_TELEMETRY_SCHEMA for row in tool_events)
            @test tool_events[1]["tool_id"] == "echo"
            @test tool_events[1]["agent_id"] == "sparkbyte"
            @test occursin(r"^[a-f0-9]{64}$", tool_events[1]["arguments_fingerprint"])
            @test !occursin("VERY_PRIVATE_TOKEN", read(joinpath(root, "full_telemetry.jsonl"), String))
            @test !occursin("PRIVATE_ARGUMENT", read(joinpath(root, "full_telemetry.jsonl"), String))
            @test !occursin("PRIVATE_RESULT", read(joinpath(root, "full_telemetry.jsonl"), String))
        finally
            Main._telem_path[] = ""
        end
    end
end
