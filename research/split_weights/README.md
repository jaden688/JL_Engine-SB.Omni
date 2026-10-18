# Optional CPU Split-Weight Reference

`src/SplitWeights.jl` defines the versioned `jl-split-weights/v1` research API. It copies a CPU tensor into balanced or explicitly scheduled contiguous ranges and checks order, shape, range coverage, and schema version before exact reassembly. `linear_output_shards` splits output rows; `linear_tensor_shards` splits the contracted input dimension and accumulates partial outputs. `layerwise_forward` applies the row-sharded operation across sequential dense layers, with per-layer partition schedules and an optional one-layer-at-a-time loader.

The implementation stays outside `src/JLEngine/` and is not wired into runtime inference. It demonstrates CPU numerical decomposition with tiny fixtures and a two-layer benchmark. It does not claim multi-device execution, lower peak memory, faster inference, quantization, tensor alignment, cross-model fusion, GPU, or NPU support. Floating-point matrix results are compared within tolerance; reassembled weights must match exactly. The current measured 128-wide two-layer benchmark had 1.326× row-sharded latency overhead and 1.824× tensorwise latency relative to one unsplit matrix multiply; see `docs/SPLIT_WEIGHT_ARCHITECTURE.md` for the full receipt.

Run the assertions with `julia --project=. -e 'using Pkg; Pkg.test()'`. Run the deterministic comparative benchmark with `julia --project=. research/split_weights/benchmark.jl [matrix_width] [batch_columns] [parts] [iterations]`.

The account-wide audit found no reusable, permissively licensed split/reassembly implementation. Existing candidates remain identified with their source commits in `audit/split_weight_inventory.md`; this module is a small reference harness, not a port of those experiments.
