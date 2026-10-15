using LinearAlgebra
using Random

include(joinpath(@__DIR__, "src", "SplitWeights.jl"))
using .SplitWeights

width = length(ARGS) >= 1 ? parse(Int, ARGS[1]) : 512
batch_columns = length(ARGS) >= 2 ? parse(Int, ARGS[2]) : 8
parts = length(ARGS) >= 3 ? parse(Int, ARGS[3]) : 4
iterations = length(ARGS) >= 4 ? parse(Int, ARGS[4]) : 12

width > 0 || error("matrix_width must be positive")
batch_columns > 0 || error("batch_columns must be positive")
iterations > 0 || error("iterations must be positive")

Random.seed!(20261015)
weights = randn(Float32, width, width)
inputs = randn(Float32, width, batch_columns)

baseline = weights * inputs
sharded = linear_output_shards(weights, inputs, parts)
isapprox(sharded, baseline; atol=2f-5, rtol=2f-5) || error("sharded output differs from unsplit baseline")

weights_plan = split_weights(weights, parts; axis=1)
reassembled = reassemble(weights_plan)
isequal(reassembled, weights) || error("weight reassembly is not exact")

baseline_time = @elapsed for _ in 1:iterations
    weights * inputs
end
sharded_time = @elapsed for _ in 1:iterations
    linear_output_shards(weights, inputs, parts)
end

println("schema_version=$(SPLIT_WEIGHT_SCHEMA_VERSION)")
println("julia_version=$(VERSION)")
println("cpu=$(Sys.CPU_NAME)")
println("threads=$(Threads.nthreads())")
println("width=$width batch_columns=$batch_columns parts=$parts iterations=$iterations")
println("max_abs_error=$(maximum(abs, sharded .- baseline))")
println("exact_weight_reassembly=true")
println("unsplit_seconds_per_call=$(baseline_time / iterations)")
println("serial_sharded_seconds_per_call=$(sharded_time / iterations)")
println("serial_sharded_over_unsplit=$(sharded_time / baseline_time)")
println("weight_array_bytes=$(sizeof(weights))")
println("plan_bytes=$(Base.summarysize(weights_plan))")

# A two-layer end-to-end CPU reference run. This keeps the same layer math and
# compares only how each weight matrix is partitioned.
layers = [weights, copy(weights)]
layer_baseline = layerwise_forward(layers, inputs; partitions=1)
layer_sharded = layerwise_forward(layers, inputs; partitions=fill(parts, length(layers)))
layer_error = maximum(abs, layer_sharded .- layer_baseline)
isapprox(layer_sharded, layer_baseline; atol=5f-5, rtol=5f-5) || error("layerwise sharded output differs from baseline")
layer_baseline_time = @elapsed for _ in 1:iterations
    layerwise_forward(layers, inputs; partitions=1)
end
layer_sharded_time = @elapsed for _ in 1:iterations
    layerwise_forward(layers, inputs; partitions=fill(parts, length(layers)))
end
tensor_sharded = linear_tensor_shards(weights, inputs, parts)
tensor_error = maximum(abs, tensor_sharded .- baseline)
isapprox(tensor_sharded, baseline; atol=5f-5, rtol=5f-5) || error("tensorwise sharded output differs from baseline")
tensor_time = @elapsed for _ in 1:iterations
    linear_tensor_shards(weights, inputs, parts)
end

println("layer_count=$(length(layers)) layerwise_max_abs_error=$layer_error")
println("layerwise_unsplit_seconds_per_call=$(layer_baseline_time / iterations)")
println("layerwise_row_sharded_seconds_per_call=$(layer_sharded_time / iterations)")
println("layerwise_row_sharded_over_unsplit=$(layer_sharded_time / layer_baseline_time)")
println("layerwise_examples_per_second_unsplit=$(length(layers) * batch_columns * iterations / layer_baseline_time)")
println("layerwise_examples_per_second_sharded=$(length(layers) * batch_columns * iterations / layer_sharded_time)")
println("tensorwise_max_abs_error=$tensor_error")
println("tensorwise_seconds_per_call=$(tensor_time / iterations)")
println("tensorwise_over_unsplit=$(tensor_time / baseline_time)")
println("scope=single-process CPU reference; no GPU backend, production model, or distributed device execution is measured")
