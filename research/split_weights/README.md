# Optional CPU Split-Weight Reference

`src/SplitWeights.jl` defines the versioned `jl-split-weights/v1` research API. It copies a CPU tensor into balanced contiguous ranges and checks order, shape, range coverage, and schema version before exact reassembly. `linear_output_shards` applies a matrix to an input batch by splitting output rows, running each piece serially on the CPU, and concatenating the rows.

The implementation stays outside `src/JLEngine/` and is not wired into runtime inference. It demonstrates a numerical decomposition with tiny fixtures; it does not claim multi-device execution, lower memory use, faster inference, quantization, layer sharding, tensor alignment, cross-model fusion, or NPU support. Floating-point matrix results are compared within tolerance; reassembled weights must match exactly.

Run the assertions with `julia --project=. -e 'using Pkg; Pkg.test()'`. Run the deterministic comparative benchmark with `julia --project=. research/split_weights/benchmark.jl [matrix_width] [batch_columns] [parts] [iterations]`.

The account-wide audit found no reusable, permissively licensed split/reassembly implementation. Existing candidates remain identified with their source commits in `audit/split_weight_inventory.md`; this module is a small reference harness, not a port of those experiments.
