using Test
using JLEngine

const BYTE = JLEngine.BYTE

@testset "Session audit scrubs credentials in transaction artifacts" begin
    mktempdir() do root
        BYTE.init_telemetry(root)

        request = """{"model":"test-model","api_key":"sk-or-v1-secretrequest","messages":[{"content":"Authorization: Bearer requestsecret"}]}"""
        tag = BYTE.audit_api_request("test-model", "openrouter", "https://example.invalid/v1/chat", request)
        @test !isempty(tag)

        request_file = joinpath(BYTE._audit_session_root[], "transactions", tag, "request.json")
        saved_request = read(request_file, String)
        @test !occursin("sk-or-v1-secretrequest", saved_request)
        @test !occursin("requestsecret", saved_request)
        @test occursin("test-model", saved_request)

        response = """{"error":"Bearer responsesecret","token":"response-token-secret","status":"failed"}"""
        BYTE.audit_api_response(tag, 401, response)
        response_file = joinpath(BYTE._audit_session_root[], "transactions", tag, "response.json")
        saved_response = read(response_file, String)
        @test !occursin("responsesecret", saved_response)
        @test !occursin("response-token-secret", saved_response)
        @test occursin("failed", saved_response)

        events = read(BYTE._audit_session_file[], String)
        @test !occursin("sk-or-v1-secretrequest", events)
        @test !occursin("responsesecret", events)
    end
end
