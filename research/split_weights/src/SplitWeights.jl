module SplitWeights

using LinearAlgebra

export SPLIT_WEIGHT_SCHEMA_VERSION, WeightShard, SplitPlan
export split_weights, reassemble, linear_output_shards, linear_tensor_shards
export layerwise_forward

const SPLIT_WEIGHT_SCHEMA_VERSION = "jl-split-weights/v1"

"""One copied, contiguous slice of a tensor along the declared axis."""
struct WeightShard{T,N}
    index::Int
    axis_range::UnitRange{Int}
    values::Array{T,N}
end

"""Versioned CPU tensor partition metadata and ordered weight shards."""
struct SplitPlan{T,N}
    schema_version::String
    original_shape::NTuple{N,Int}
    axis::Int
    shards::Vector{WeightShard{T,N}}
end

function _validate_axis(axis::Integer, dimensions::Integer)
    1 <= axis <= dimensions || throw(ArgumentError("axis must be between 1 and $dimensions"))
    return Int(axis)
end

function _balanced_ranges(length_on_axis::Int, parts::Int)
    parts > 0 || throw(ArgumentError("parts must be positive"))
    parts <= length_on_axis || throw(ArgumentError("parts cannot exceed the size of the split axis"))

    width, remainder = divrem(length_on_axis, parts)
    ranges = UnitRange{Int}[]
    first_index = 1
    for index in 1:parts
        shard_width = width + (index <= remainder ? 1 : 0)
        last_index = first_index + shard_width - 1
        push!(ranges, first_index:last_index)
        first_index = last_index + 1
    end
    return ranges
end

function _scheduled_ranges(length_on_axis::Int, widths::AbstractVector{<:Integer})
    isempty(widths) && throw(ArgumentError("partition schedule cannot be empty"))
    all(width -> width > 0, widths) || throw(ArgumentError("partition widths must be positive"))
    sum(widths) == length_on_axis || throw(ArgumentError("partition widths must sum to the split dimension length"))
    ranges = UnitRange{Int}[]
    first_index = 1
    for width in widths
        last_index = first_index + Int(width) - 1
        push!(ranges, first_index:last_index)
        first_index = last_index + 1
    end
    return ranges
end

function _axis_view(array::Array{T,N}, axis::Int, axis_range::UnitRange{Int}) where {T,N}
    selectors = ntuple(dimension -> dimension == axis ? axis_range : Colon(), N)
    return view(array, selectors...)
end

"""
    split_weights(weights::Array, parts; axis=ndims(weights))

Copy an in-memory CPU tensor into balanced contiguous shards along `axis`.
This is a data-layout operation; it does not distribute work across devices.
"""
function split_weights(weights::Array{T,N}, parts::Integer; axis::Integer=ndims(weights)) where {T,N}
    N > 0 || throw(ArgumentError("zero-dimensional arrays cannot be split"))
    split_axis = _validate_axis(axis, N)
    parts > 0 || throw(ArgumentError("parts must be positive"))
    parts <= typemax(Int) || throw(ArgumentError("parts is too large"))
    part_count = Int(parts)
    ranges = _balanced_ranges(size(weights, split_axis), part_count)
    shards = WeightShard{T,N}[]

    for (index, axis_range) in enumerate(ranges)
        push!(shards, WeightShard(index, axis_range, Array(_axis_view(weights, split_axis, axis_range))))
    end

    return SplitPlan(
        SPLIT_WEIGHT_SCHEMA_VERSION,
        size(weights),
        split_axis,
        shards,
    )
end

"""Split a CPU tensor using an explicit ordered list of positive shard widths."""
function split_weights(weights::Array{T,N}, widths::AbstractVector{<:Integer}; axis::Integer=ndims(weights)) where {T,N}
    N > 0 || throw(ArgumentError("zero-dimensional arrays cannot be split"))
    split_axis = _validate_axis(axis, N)
    ranges = _scheduled_ranges(size(weights, split_axis), widths)
    shards = [WeightShard(index, range, Array(_axis_view(weights, split_axis, range))) for (index, range) in enumerate(ranges)]
    return SplitPlan(SPLIT_WEIGHT_SCHEMA_VERSION, size(weights), split_axis, shards)
end

"""Validate shard ordering and reconstruct the original CPU tensor."""
function reassemble(plan::SplitPlan{T,N}) where {T,N}
    plan.schema_version == SPLIT_WEIGHT_SCHEMA_VERSION ||
        throw(ArgumentError("unsupported split-weight schema $(plan.schema_version)"))
    _validate_axis(plan.axis, N)
    axis_length = plan.original_shape[plan.axis]
    output = Array{T,N}(undef, plan.original_shape)
    next_index = 1

    for (expected_index, shard) in enumerate(plan.shards)
        shard.index == expected_index || throw(ArgumentError("shard indexes must be contiguous and ordered"))
        isempty(shard.axis_range) && throw(ArgumentError("shard ranges cannot be empty"))
        first(shard.axis_range) == next_index || throw(ArgumentError("shard ranges must be contiguous and non-overlapping"))
        last(shard.axis_range) <= axis_length || throw(ArgumentError("shard range exceeds the original shape"))

        expected_shape = ntuple(
            dimension -> dimension == plan.axis ? length(shard.axis_range) : plan.original_shape[dimension],
            N,
        )
        size(shard.values) == expected_shape || throw(ArgumentError("shard shape does not match its range"))

        copyto!(_axis_view(output, plan.axis, shard.axis_range), shard.values)
        next_index = last(shard.axis_range) + 1
    end

    next_index == axis_length + 1 || throw(ArgumentError("shard ranges do not cover the original tensor"))
    return output
end

"""
    linear_output_shards(weights, inputs, parts)

Compute `weights * inputs` by splitting output rows into CPU shards, evaluating
each shard, and concatenating the output rows. This is a serial reference path
for numerical comparison, not a parallel or accelerator implementation.
"""
function linear_output_shards(weights::Matrix{T}, inputs::Matrix{S}, parts_or_schedule::Union{Integer, AbstractVector{<:Integer}}) where {T,S}
    size(weights, 2) == size(inputs, 1) ||
        throw(DimensionMismatch("weight input width must equal input row count"))
    plan = split_weights(weights, parts_or_schedule; axis=1)
    outputs = [shard.values * inputs for shard in plan.shards]
    return reduce(vcat, outputs)
end

"""
    linear_tensor_shards(weights, inputs, parts_or_schedule)

Partition the contracted input dimension. Each shard computes `W[:, J] * X[J, :]`;
the partial output matrices are summed. Floating point accumulation order differs from
the unsplit BLAS operation, so compare outputs with an explicit tolerance.
"""
function linear_tensor_shards(weights::Matrix{T}, inputs::Matrix{S}, parts_or_schedule::Union{Integer, AbstractVector{<:Integer}}) where {T,S}
    size(weights, 2) == size(inputs, 1) ||
        throw(DimensionMismatch("weight input width must equal input row count"))
    plan = split_weights(weights, parts_or_schedule; axis=2)
    partials = [shard.values * _axis_view(inputs, 1, shard.axis_range) for shard in plan.shards]
    output = first(partials)
    for partial in Iterators.drop(partials, 1)
        output .+= partial
    end
    return output
end

function _layer_parts(partitions::Integer, index::Int)
    return Int(partitions)
end
function _layer_parts(partitions::AbstractVector{<:Integer}, index::Int)
    index <= length(partitions) || throw(ArgumentError("partition schedule must provide one part count per layer"))
    return Int(partitions[index])
end

"""Run a sequence of dense CPU layers, applying activation after each layer."""
function layerwise_forward(weights::AbstractVector{<:AbstractMatrix}, inputs::AbstractMatrix;
        partitions::Union{Integer, AbstractVector{<:Integer}}=1, activation=identity)
    isempty(weights) && throw(ArgumentError("at least one layer is required"))
    partitions isa AbstractVector && length(partitions) != length(weights) &&
        throw(ArgumentError("partition schedule must provide one part count per layer"))
    value = inputs
    for (index, weight) in enumerate(weights)
        value = activation.(linear_output_shards(weight, value, _layer_parts(partitions, index)))
    end
    return value
end

"""Load one dense CPU layer at a time, compute it, and release the local weight reference."""
function layerwise_forward(load_layer::Function, layer_count::Integer, inputs::AbstractMatrix;
        partitions::Union{Integer, AbstractVector{<:Integer}}=1, activation=identity, memory_aware::Bool=false)
    layer_count > 0 || throw(ArgumentError("layer_count must be positive"))
    partitions isa AbstractVector && length(partitions) != layer_count &&
        throw(ArgumentError("partition schedule must provide one part count per layer"))
    value = inputs
    for index in 1:layer_count
        weights = load_layer(index)
        weights isa AbstractMatrix || throw(ArgumentError("layer loader must return a matrix"))
        value = activation.(linear_output_shards(weights, value, _layer_parts(partitions, index)))
        weights = nothing
        memory_aware && GC.gc(false)
    end
    return value
end

end # module SplitWeights
