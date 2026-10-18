# Split-Weight CPU Benchmark Receipt

## Run

- Command: `julia --project=. research/split_weights/benchmark.jl 128 8 4 5`
- Runtime: Julia 1.12.6, Windows x86_64, one Julia thread, CPU reported as `znver5`.
- Fixture: deterministic two-layer CPU reference, batch 128, width 8, four partitions, five measured repetitions. This is a small numerical fixture, not a pretrained model.

## Results

| Path | Time per call | Throughput | Maximum absolute output difference |
| --- | ---: | ---: | ---: |
| Unsplit two-layer baseline | 55.24 µs | 289,645 layer-examples/s | Reference |
| Row-sharded two-layer execution | 73.24 µs | 218,460 layer-examples/s | 0 |

The measured row-sharded path took 1.326× the baseline time (about 32.6% slower) and delivered about 24.6% lower throughput. Its output matched the baseline exactly for this fixture.

The separate tensorwise contraction experiment reported maximum absolute difference `1.7166138e-5` and took 1.824× the single-layer baseline time. This numeric delta is measured against the current Float32 fixture; it is not an accuracy result for a language model.

## Limits

The harness does not report peak memory or load/unload memory savings. It exercises CPU execution only; no GPU, NPU, 6 GiB VRAM, model quality, or multi-device result is established. These measurements show overhead on the small fixture and do not establish a performance benefit. Re-run the command on the target host before comparing future changes; timings are machine- and load-dependent.
