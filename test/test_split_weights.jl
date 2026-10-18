include(joinpath(@__DIR__, "..", "research", "split_weights", "src", "SplitWeights.jl"))
using .SplitWeights
using LinearAlgebra

@testset "split weight round trip and CPU linear output sharding" begin
    weights = reshape(Int16.(1:35), 5, 7)
    plan = split_weights(weights, 3; axis=1)

    @test plan.schema_version == "jl-split-weights/v1"
    @test length(plan.shards) == 3
    @test [size(shard.values, 1) for shard in plan.shards] == [2, 2, 1]
    @test reassemble(plan) == weights

    independent = split_weights(weights, 3; axis=1)
    independent.shards[1].values[1, 1] = -1
    @test weights[1, 1] == 1

    @test_throws ArgumentError split_weights(weights, 0; axis=1)
    @test_throws ArgumentError split_weights(weights, 6; axis=1)
    @test_throws ArgumentError split_weights(weights, 2; axis=3)

    missing_row = SplitWeights.WeightShard(
        2,
        4:5,
        reshape(Int16.(1:14), 2, 7),
    )
    invalid = SplitWeights.SplitPlan(
        plan.schema_version,
        plan.original_shape,
        plan.axis,
        [plan.shards[1], missing_row, plan.shards[3]],
    )
    @test_throws ArgumentError reassemble(invalid)

    matrix = reshape(Float64.(1:15), 5, 3) ./ 10
    batch = reshape(Float64.(1:6), 3, 2) ./ 7
    expected = matrix * batch
    actual = linear_output_shards(matrix, batch, 3)
    @test size(actual) == size(expected)
    @test isapprox(actual, expected; atol=1e-12, rtol=1e-12)
end

@testset "Split-weight scheduled tensor and layerwise CPU execution" begin
    weights = reshape(Float64.(1:20), 4, 5) ./ 13
    inputs = reshape(Float64.(1:15), 5, 3) ./ 11
    baseline = weights * inputs

    scheduled = split_weights(weights, [1, 2, 2]; axis=2)
    @test reassemble(scheduled) == weights
    @test isapprox(linear_tensor_shards(weights, inputs, [1, 2, 2]), baseline; atol=1e-12, rtol=1e-12)
    @test isapprox(linear_output_shards(weights, inputs, [1, 3]), baseline; atol=1e-12, rtol=1e-12)
    @test_throws ArgumentError split_weights(weights, [2, 2]; axis=2)

    layer1 = reshape(Float64.(1:20), 5, 4) ./ 17
    layer2 = reshape(Float64.(1:15), 3, 5) ./ 19
    input = reshape(Float64.(1:8), 4, 2) ./ 7
    layers = [layer1, layer2]
    expected = tanh.(layer2 * tanh.(layer1 * input))
    actual = layerwise_forward(layers, input; partitions=[2, 3], activation=tanh)
    @test isapprox(actual, expected; atol=1e-12, rtol=1e-12)

    loads = Int[]
    streamed = layerwise_forward(index -> (push!(loads, index); layers[index]), 2, input;
        partitions=[2, 3], activation=tanh, memory_aware=true)
    @test loads == [1, 2]
    @test isapprox(streamed, expected; atol=1e-12, rtol=1e-12)
end
