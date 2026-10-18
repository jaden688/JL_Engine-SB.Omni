using Test
using JLEngine

@testset "Julian quarry results preserve provenance and require review" begin
    hunt = Dict(
        "task" => "tool schema example",
        "hunt_id" => "hunt-abc",
        "hits" => [
            Dict("repo_full_name" => "owner/repo", "path" => "src/tool.jl", "language" => "Julia", "license_spdx" => "MIT", "allowed" => true, "score" => 1.25, "symbols" => ["tool_demo"], "preview" => "function tool_demo end"),
            Dict("repo_full_name" => "blocked/repo", "path" => "code.py", "language" => "Python", "license_spdx" => "NOASSERTION", "allowed" => false, "score" => 0.5),
        ],
    )
    results = normalize_julian_results(hunt)
    @test results["hunt_id"] == "hunt-abc"
    @test results["activation_performed"] == false
    @test length(results["candidates"]) == 2
    first_candidate = results["candidates"][1]
    @test first_candidate["provenance"]["repository"] == "owner/repo"
    @test first_candidate["provenance"]["path"] == "src/tool.jl"
    @test first_candidate["promotion_status"] == "operator_review_required"
    @test first_candidate["activation_status"] == "not_activated"
    @test results["candidates"][2]["promotion_status"] == "blocked"
    @test results["candidates"][2]["provenance"]["source_sha"] == "not-reported"
    @test_throws ArgumentError scout_julian_quarry(".", " ")
end

@testset "Julian local scout CLI integration" begin
    julian_root = joinpath(@__DIR__, "..", "JulianMetaMorph", "JulianMetaMorph")
    mktempdir() do temp_dir
        database = joinpath(temp_dir, "quarry.db")
        touch(database)
        result = scout_julian_quarry(julian_root, "adapter integration fixture"; db_path=database)
        @test result["activation_performed"] == false
        @test result["task"] == ""
        @test isempty(result["candidates"])
    end
end
