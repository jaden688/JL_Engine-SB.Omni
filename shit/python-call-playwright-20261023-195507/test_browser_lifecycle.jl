using Test
using JLEngine

@testset "Browser automation stays outside Julia/PythonCall" begin
    stack = JLEngine._start_browser_context()
    @test stack.pw_instance === nothing
    @test stack.browser === nothing
    @test stack.browser_context === nothing
    @test JLEngine.BYTE._state[:browser_context] === nothing
end

@testset "Subprocess browser recovers after navigation failure" begin
    previous = JLEngine.BYTE._state[:browser_context]
    JLEngine.BYTE._state[:browser_context] = nothing
    try
        for _ in 1:2
            result = JLEngine.BYTE.tool_browse_url(Dict("url" => "http://127.0.0.1:1/"))
            @test haskey(result, "error")
        end
        result = JLEngine.BYTE.tool_browse_url(Dict("url" => "data:text/html,<body>subprocess-browser-ok</body>"))
        @test !haskey(result, "error")
        @test get(result, "content", "") == "subprocess-browser-ok"
        result = JLEngine.BYTE.tool_playwright_interact(Dict("url" => "data:text/html,<body>interaction-ok</body>", "actions" => [Dict("type" => "read")]))
        @test occursin("interaction-ok", string(result))
        @test occursin("read", string(result))
    finally
        JLEngine.BYTE._state[:browser_context] = previous
    end
end
