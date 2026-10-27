using Test
using JLEngine

@testset "Browser starts lazily; PythonCall runs async Playwright per interaction" begin
    stack = JLEngine._start_browser_context()
    @test stack.pw_instance === nothing
    @test stack.browser === nothing
    @test stack.browser_context === nothing
    @test JLEngine.BYTE._state[:browser_context] === nothing
end

@testset "PythonCall async browser recovers after navigation failure" begin
    previous = JLEngine.BYTE._state[:browser_context]
    JLEngine.BYTE._state[:browser_context] = nothing
    try
        for _ in 1:2
            result = JLEngine.BYTE.tool_browse_url(Dict("url" => "http://127.0.0.1:1/"))
            @test haskey(result, "error")
        end
        result = JLEngine.BYTE.tool_browse_url(Dict("url" => "data:text/html,<body>pythoncall-browser-ok</body>"))
        @test !haskey(result, "error")
        @test get(result, "content", "") == "pythoncall-browser-ok"
        result = JLEngine.BYTE.tool_playwright_interact(Dict("url" => "data:text/html,<body>interaction-ok</body>", "actions" => [Dict("type" => "read")]))
        @test get(result, "status", "") in ("ok", "partial_or_failed")
        @test occursin("interaction-ok", string(result))
        @test occursin("read", string(result))
        @test !occursin("PythonCall Playwright invocation failed", string(result))

        # Bad per-action input should produce a contained action error, not crash
        # the Python worker or poison the next browser interaction.
        result = JLEngine.BYTE.tool_playwright_interact(Dict(
            "url" => "data:text/html,<body>bad-action-survives</body>",
            "actions" => [Dict("type" => "wait", "value" => "not-a-number")]
        ))
        @test get(result, "status", "") == "partial_or_failed"
        @test occursin("not-a-number", string(result))
        @test occursin("wait", string(result))

        result = JLEngine.BYTE.tool_playwright_interact(Dict(
            "url" => "data:text/html,<body>bad-action-next-run</body>",
            "actions" => [Dict("type" => "read")]
        ))
        @test get(result, "status", "") == "ok"
        @test occursin("bad-action-next-run", string(result))
    finally
        JLEngine.BYTE._state[:browser_context] = previous
    end
end


@testset "Browser runner resolves from engine root outside unrelated cwd" begin
    mktempdir() do unrelated_root
        mkdir(joinpath(unrelated_root, "data"))
        cd(unrelated_root) do
            result = JLEngine.BYTE.tool_playwright_interact(Dict(
                "url" => "data:text/html,<body>runner-root-stable</body>",
                "actions" => [Dict("type" => "read")]
            ))
            @test get(result, "status", "") == "ok"
            @test occursin("runner-root-stable", string(result))
        end
    end
end
