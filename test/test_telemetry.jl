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

@testset "Append-only telemetry survives a clean store reopen" begin
    mktempdir() do root
        path = joinpath(root, "execution_events.jsonl")
        first_store = open_telemetry_store(path)
        first_event = telemetry_event(
            "tool_execution_completed";
            request_id="task-request-7", agent_id="agent-a", turn_id="task-7",
            tool_id="fixture", arguments=Dict("secret" => "never persisted"), result="ok", status="ok",
        )
        append_telemetry_event!(first_store, first_event)
        append_telemetry_event!(first_store, telemetry_event(
            "agent_turn_completed";
            request_id="task-request-7", agent_id="agent-b", turn_id="task-7", status="ok",
        ))

        reopened = read_telemetry_events(path; request_id="task-request-7", limit=10)
        @test length(reopened) == 2
        @test all(event["schema"] == JL_TELEMETRY_SCHEMA for event in reopened)
        @test all(event["turn_id"] == "task-7" for event in reopened)
        @test reopened[1]["arguments_fingerprint"] == first_event["arguments_fingerprint"]
        @test !occursin("never persisted", read(path, String))
        @test length(read_telemetry_events(path; agent_id="agent-a")) == 1
    end
end

if !isdefined(Main, :log_tool_call)
    include(joinpath(@__DIR__, "..", "BYTE", "src", "Telemetry.jl"))
end

@testset "BYTE tool traces share the envelope and omit raw arguments/results" begin
    mktempdir() do root
        previous_store = JLEngine._SHARED_TELEMETRY_STORE[]
        open_telemetry_store(joinpath(root, "execution_events.jsonl"); install_shared=true)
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
            shared_rows = read_telemetry_events(joinpath(root, "execution_events.jsonl"))
            shared_tools = filter(row -> startswith(row["event"], "tool_execution_"), shared_rows)
            @test length(shared_tools) == 2
            @test all(row["schema"] == JL_TELEMETRY_SCHEMA for row in shared_tools)
        finally
            Main._telem_path[] = ""
            set_shared_telemetry_store!(previous_store)
        end
    end
end
