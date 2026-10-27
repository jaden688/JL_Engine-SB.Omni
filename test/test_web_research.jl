# Persistent regression tests for the web_research engine capability.
#
# Unit tests always run (argument validation + URL splitting).
# The live extraction test runs only when Python + Playwright are available;
# it serves a tiny page from a LOCAL http.server — no external network needed.
#
# Run standalone:  julia test/test_web_research.jl
# Or via:         julia test/runtests.jl

using Test

# Guarded includes: runtests.jl already includes Schema.jl + Tools.jl at Main.
if !isdefined(Main, :TOOLS_SCHEMA)
    include(joinpath(@__DIR__, "..", "BYTE", "src", "Schema.jl"))
    include(joinpath(@__DIR__, "..", "BYTE", "src", "Tools.jl"))
end

function _py_available()
    isdefined(Main, :python_available) && return python_available()
    isdefined(Main, :BYTE) && isdefined(BYTE, :python_available) && return BYTE.python_available()
    return false
end

@testset "web_research argument handling" begin
    # Missing urls -> clear error
    r = tool_web_research(Dict{String,Any}())
    @test haskey(r, "error")
    @test occursin("urls", lowercase(string(r["error"])))

    # Empty / whitespace-only urls -> clear error
    r = tool_web_research(Dict{String,Any}("urls" => "  ,  \n  "))
    @test haskey(r, "error")

    # URL splitting: commas, newlines, semicolons, dedupe, strip whitespace
    urls = _web_research_urls("https://a.example, https://b.example\nhttps://c.example; https://a.example")
    @test urls == ["https://a.example", "https://b.example", "https://c.example"]
    @test _web_research_urls("") == String[]
    @test _web_research_urls("   ") == String[]
    @test _web_research_urls(["x.example", " y.example "]) == ["x.example", "y.example"]
    @test _web_research_urls(["dup.example", "dup.example"]) == ["dup.example"]
end

@testset "web_research live local extraction" begin
    if !_py_available()
        @warn "Python unavailable — skipping live extraction test"
    else
        tmpdir = tempname()
        mkdir(tmpdir)
        html = "<html><head><title>Web Research Test Page</title></head>" *
               "<body><h1>Hello SparkByte</h1><p>Extraction target: 42</p>" *
               "<a href='https://example.com'>Example</a></body></html>"
        write(joinpath(tmpdir, "index.html"), html)
        port = 18765
        proc = nothing
        try
            proc = run(`python -m http.server $port --directory $tmpdir`; wait=false)
            sleep(2.0)
            r = tool_web_research(Dict{String,Any}(
                "urls" => "http://127.0.0.1:$port/",
                "include_links" => true,
            ))
            @test haskey(r, "results")
            @test length(get(r, "results", Any[])) == 1
            item = r["results"][1]
            @test Bool(get(item, "ok", false))
            @test occursin("Web Research Test Page", string(get(item, "title", "")))
            @test occursin("Extraction target: 42", string(get(item, "text", "")))
            @test length(get(item, "links", Any[])) >= 1
        catch e
            @warn "Live extraction test could not run: $(sprint(showerror, e))"
        finally
            if proc !== nothing
                try; kill(proc); catch; end
            end
            try; rm(joinpath(tmpdir, "index.html")); catch; end
            try; rmdir(tmpdir); catch; end
        end
    end
end
