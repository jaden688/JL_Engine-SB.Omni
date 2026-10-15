module SplitWeights

using LinearAlgebra

export SPLIT_WEIGHT_SCHEMA_VERSION, WeightShard, SplitPlan
export split_weights, reassemble, linear_output_shards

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
function linear_output_shards(weights::Matrix{T}, inputs::Matrix{S}, parts::Integer) where {T,S}
    size(weights, 2) == size(inputs, 1) ||
        throw(DimensionMismatch("weight input width must equal input row count"))
    plan = split_weights(weights, parts; axis=1)
    outputs = [shard.values * inputs for shard in plan.shards]
    return reduce(vcat, outputs)
end

end # module SplitWeights
