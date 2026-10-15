# Optional Split-Weight Architecture

## Implemented reference operation

`research/split_weights/src/SplitWeights.jl` defines `jl-split-weights/v1` for dense CPU arrays. For a matrix weight (W \in \mathbb{R}^{m\times n}) and input batch (X \in \mathbb{R}^{n\times b}), split output rows into contiguous balanced or configured ranges (I_k), producing (W_k=W[I_k,:]). The reference operation computes (Y_k=W_kX) serially and concatenates the row blocks. Algebraically, `vcat(Y₁,…,Yₖ) = WX` because every output row is computed from the same input columns and same weight values. Explicit width schedules must be positive and sum to the split dimension.

Shards are copied. Reassembly validates the schema version, axis, shard indexes, contiguous non-overlapping ranges, exact shard shapes, and complete coverage before concatenating the tensor. The test requires exact equality after weight reassembly and tolerance-based equality for floating-point matrix multiplication. The only current backend is one CPU process.

The module also supports tensorwise splitting along W's contracted input dimension: each partial matrix multiplies the matching slice of X, then partial outputs are accumulated. `layerwise_forward` applies this output-row operation independently across sequential dense layers with per-layer partition counts and a caller-provided activation. Its loader form asks the host for one layer at a time and releases its local reference after computation; it does not promise OS-level memory reclamation or disk-backed paging.

## Local receipt

`julia --project=. research/split_weights/benchmark.jl 512 8 4 20` on Julia 1.12.6 / `znver5` (one Julia thread) produced:

| Measurement | Result |
|---|---:|
| Weight shape / batch / partitions | 512×512 / 8 / 4 |
| Maximum absolute output difference | 6.1035156e-5 |
| Exact weight reassembly | true |
| Unsplit CPU multiply | 0.00031073 s/call |
| Serial row-sharded multiply | 0.000456475 s/call |
| Sharded / unsplit time | 1.469× |
| Original weight storage | 1,048,576 bytes |
| Split plan summary size | 1,049,163 bytes |

This fixture validates the row-split equation and metadata checks. It shows extra overhead and copied weight storage on this small CPU run. It does not demonstrate a speed or memory benefit.

An end-to-end two-layer run on the current Windows host used `julia --project=. research/split_weights/benchmark.jl 128 8 4 5` (Julia 1.12.6, `znver5`, one thread, Float32). Exact row-sharded layer output had max absolute difference 0.0. Average baseline was 55.24 μs/call; row-sharded was 73.24 μs/call (1.326× slower), with measured batch-layer throughput 289,645 versus 218,460 examples/s. The tensorwise operation had max absolute difference 1.72e-5 and ran 1.824× the single-layer baseline time. These are short microbenchmarks; allocation/peak GPU memory and model-level accuracy were not measured.

## Separate experiments and unsupported operations

The `JL-Engine.NOW` branch experiment aligns hidden activation coordinates with an orthogonal Procrustes map and injects a blend before later model-A layers. That is activation fusion, not weight decomposition, model-weight fusion, or shard/reassembly. It remains separate in the source branch because its license is All Rights Reserved and its input corpus includes .NET files not present here. See `audit/split_weight_inventory.md` for source identifiers and run receipts.

There is no implementation here for low-rank tensor decomposition, quantization, device-to-device layer scheduling, activation transfer across devices, true memory offloading, cross-model weight alignment/fusion, GPU/NPU execution, or distributed scheduling. No hardware claim follows from the CPU harness or the separate RTX 4050 activation-fusion run. The loader API is sequential CPU layer loading only.

## Promotion gates

Keep this module outside `src/JLEngine/` until a candidate has: (1) a licensed source and exact artifact provenance; (2) reversible reconstruction or a stated numerical tolerance; (3) comparison with the same unsplit inference path; (4) deterministic fixtures and functional/accuracy checks; (5) peak memory, latency, and throughput measurements within the target 6 GiB VRAM budget; (6) device execution verified from the actual runtime; and (7) cross-model fusion separated from ordinary single-model sharding. Do not claim production inference, quality gains, or accelerator support before those checks pass.
