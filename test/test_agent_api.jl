using Test
using JLEngine
using HTTP
using JSON3

@testset "Authenticated isolated MPF agent APIs" begin
    previous_store = JLEngine._SHARED_TELEMETRY_STORE[]
    mktempdir() do telemetry_root
    open_telemetry_store(joinpath(telemetry_root, "execution_events.jsonl"); install_shared=true)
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
    hosted_profile = load_agent_file(joinpath(root, "data", "agents", "SparkByte_Full.json"))
    hosted_profile["hosted_api"] = Dict("enabled" => true, "host" => "127.0.0.1", "port" => 9123, "scopes" => ["turn"])
    engine.capsule_agent_data["SparkByte"] = hosted_profile
    mpf_api = agent_api_config(engine, "SparkByte"; token_resolver=(name, api) -> "operator-managed-token")
    @test mpf_api.port == 9123
    @test mpf_api.token == "operator-managed-token"
    @test mpf_api.scopes == ["turn"]

    spark = start_agent_api!(engine, AgentAPIConfig("sparkbyte", "SparkByte"; token="spark-token", scopes=["turn", "events"], backend_id="noop-stub"))
    slappy = start_agent_api!(engine, AgentAPIConfig("slappy", "Slappy"; token="slappy-token", backend_id="noop-stub"))
    scoped = start_agent_api!(engine, AgentAPIConfig("scoped", "SparkByte"; token="scoped-token", scopes=String[], backend_id="noop-stub"))
    try
        @test agent_api_port(spark) != agent_api_port(slappy)
        base_spark = "http://127.0.0.1:$(agent_api_port(spark))"
        base_slappy = "http://127.0.0.1:$(agent_api_port(slappy))"

        health = HTTP.request("GET", base_spark * "/health")
        @test health.status == 200
        @test JSON3.read(String(health.body))["agent_id"] == "sparkbyte"
        discovery = HTTP.request("GET", base_slappy * "/.well-known/agents.json")
        @test discovery.status == 200
        @test JSON3.read(String(discovery.body))["agents"][1]["id"] == "slappy"

        denied = HTTP.request("POST", base_spark * "/v1/agents/sparkbyte/turn", ["Content-Type" => "application/json"], JSON3.write(Dict("message" => "unauthorized")); status_exception=false)
        @test denied.status == 401
        @test JSON3.read(String(denied.body))["error"]["code"] == "unauthorized"
        scope_denied = HTTP.request("POST", "http://127.0.0.1:$(agent_api_port(scoped))/v1/agents/scoped/turn", ["Authorization" => "Bearer scoped-token", "Content-Type" => "application/json"], JSON3.write(Dict("message" => "scope denied")); status_exception=false)
        @test scope_denied.status == 403
        @test JSON3.read(String(scope_denied.body))["error"]["code"] == "scope_forbidden"

        spark_response = Ref{Any}()
        slappy_response = Ref{Any}()
        @sync begin
            @async spark_response[] = HTTP.request("POST", base_spark * "/v1/agents/sparkbyte/turn", ["Authorization" => "Bearer spark-token", "Content-Type" => "application/json"], JSON3.write(Dict("message" => "spark independent turn")))
            @async slappy_response[] = HTTP.request("POST", base_slappy * "/v1/agents/slappy/turn", ["Authorization" => "Bearer slappy-token", "Content-Type" => "application/json"], JSON3.write(Dict("message" => "slappy independent turn")))
        end
        @test spark_response[].status == 200
        @test slappy_response[].status == 200
        spark_payload = JSON3.read(String(spark_response[].body))
        slappy_payload = JSON3.read(String(slappy_response[].body))
        @test spark_payload["reply"] == "spark independent turn"
        @test slappy_payload["reply"] == "slappy independent turn"
        @test length(spark.engine.memory_system.agent_store["SparkByte"]["recent_interactions"]) == 1
        @test length(slappy.engine.memory_system.agent_store["Slappy"]["recent_interactions"]) == 1
        @test spark.engine !== slappy.engine
        @test !isempty(spark.events) && !isempty(slappy.events)
        @test all(event["schema"] == JL_TELEMETRY_SCHEMA for event in spark.events)
        spark_request_id = String(spark_payload["request_id"])
        spark_turn_id = String(spark_payload["turn_id"])
        @test any(event -> event["event"] == "backend_request_completed" && event["request_id"] == spark_request_id && event["turn_id"] == spark_turn_id, spark.events)

        trace = HTTP.request("GET", base_spark * "/v1/agents/sparkbyte/events", ["Authorization" => "Bearer spark-token"])
        trace_payload = JSON3.read(String(trace.body))
        @test trace.status == 200
        @test any(event -> event["event"] == "backend_request_completed" && event["request_id"] == spark_request_id, trace_payload["events"])
        slappy_trace = HTTP.request("GET", base_slappy * "/v1/agents/slappy/events", ["Authorization" => "Bearer slappy-token"]; status_exception=false)
        @test slappy_trace.status == 403
        @test JSON3.read(String(slappy_trace.body))["error"]["code"] == "scope_forbidden"

        mismatch = @test_throws ArgumentError start_agent_api!(engine, AgentAPIConfig("public", "SparkByte"; token="required", host="0.0.0.0"))
    finally
        close_agent_api!(spark)
        close_agent_api!(slappy)
        close_agent_api!(scoped)
    end
    end
    set_shared_telemetry_store!(previous_store)
end
