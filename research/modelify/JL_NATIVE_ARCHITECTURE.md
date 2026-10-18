# JL Engine native-model architecture reconnaissance

Status: source-backed research snapshot, 2026-10-16. This document distinguishes executable Julia code from configuration and research prototypes; it is not a claim that a production-native language model exists.

## Canonical runtime and executable paths

The package entry is `src/JLEngine.jl`, which includes `src/JLEngine/{Types,Config,Telemetry,MPF,JulianAdapter,Capsule,Signals,Behavior,Rhythm,Drift,Memory,Aperture,State,AgentManager,Backends,Core,AgentAPI}.jl`. `src/JLEngine/Core.jl` constructs `JLEngineCore`, analyzes turns, updates runtime state, and dispatches `run_turn!`/`invoke_agent!`. The external text-generation boundary is `src/JLEngine/Backends.jl`; deterministic policy and authorization remain in the host. These components are **IMPLEMENTED**; the test suite includes runtime-state, MPF, authorization, invocation-contract and engine tests (**TESTED**, with exact coverage limited to those tests).

## Behavioral and MPF architecture

| Component | Evidence | Classification |
|---|---|---|
| MPF profile loading/runtime | `src/JLEngine/MPF.jl`, `src/JLEngine/AgentManager.jl`, `src/JLEngine/Core.jl`; profile and runtime-state tests | IMPLEMENTED, TESTED |
| Signals and deterministic feature extraction | `src/JLEngine/Signals.jl`; consumed from `Core.jl` | IMPLEMENTED; test coverage should be read from focused tests |
| Behavior state transitions | `src/JLEngine/Behavior.jl`: `BehaviorStateMachine`, `transition_by_trigger!`, blend computation | IMPLEMENTED; configuration supplies states/triggers, but the transition algorithm is Julia code |
| Rhythm, drift, aperture, memory | `src/JLEngine/{Rhythm,Drift,Aperture,Memory,State}.jl`, wired by `Core.jl` | IMPLEMENTED deterministic runtime components; not trainable neural layers |
| MPF JSON/profile declarations | files under `agents/` and related profile/config paths | CONFIGURATION ONLY as declarations; execution comes from the Julia runtime above |
| Backend selection | `src/JLEngine/Backends.jl` | IMPLEMENTED provider adapters; not a native learned model |
| Checkpoint-like agent capsule | `src/JLEngine/Capsule.jl` | IMPLEMENTED agent/runtime capsule serialization; not neural optimizer/model checkpointing |

Good teacher-label candidates for later approximation are outputs of `transition_by_trigger!`, `update_dynamic_weight!`, and deterministic signal/aperture decisions. Capturing labels must call the real runtime and record its relevant state, not infer decisions from MPF JSON alone. No learned predictor should gain tool authorization.

## NHIT computation (separate experimental implementation)

The inspected implementation is in the separate `franken_ao_nhit1b` tree (`nhit.h`, `nhit.c`, `jl_lm.c`), not the canonical JL Engine package. Its computational identity is a finite circular domain of 64 positions. For each output position, the kernel computes `out[k] = sum_j input[j] * taps[(k-j) mod 64]`; the C path uses INT8 activations, packed signed INT4 taps, INT32 accumulation, arithmetic right shift and saturation to INT8, with ReLU between stacked kernels. Grouped processing runs independent heads/groups and combines them as implemented by that kernel. The C implementation and loader are **IMPLEMENTED/TESTED** within their own harness. They do not constitute a trainable sequence model.

The C language-model path embeds bytes into 64-wide vectors, rotates by token position, accumulates across context and applies its integer conversion before the grouped ring kernels and integer readout. The Python `train_multihead.py` prototype uses PyTorch FFT circular convolution and a straight-through fake-quantization path (**EXPERIMENTAL**); its `export_multihead.py` writes `NH2T`, which is not the strict C loader's `NHIT` format. Do not report that export as C-loader compatible. The precise loader contract remains defined by `jl_lm_load` and the C bundle; this research module does not yet emit that format.

The integer arithmetic is not directly differentiable. A viable training path is floating-point relaxation of the same circular indexing and ReLU, analytic gradients for that operation, then quantized evaluation. This provides a gradient for the relaxed operator, not for discrete rounding/saturation. STE/QAT can pass gradients through quantizers but optimizes a surrogate and can mismatch the deployed integer graph; alternative derivative-free optimization scales poorly with the number of taps/embeddings. The implementation below presently validates the float operator and probes a quantized ring core; integer model-level parity remains an open gate.

## Native trainable probe

`research/modelify/jl_native_model/native_ring.jl` is a from-scratch Julia/Float32 research implementation. `ring_forward` uses explicit modular indexing (not attention or FFT); `ring_backward` implements the analytic reverse derivative. `SequenceModel` adds learned token embeddings, position-dependent ring rotations, trainable ring taps, ReLU and a learned vocabulary readout. Adam moments and parameters are stored in the Julia `Serialization` checkpoint. This is **EXPERIMENTAL** and is not yet wired into `JLEngineCore` or compatible with the C `NHIT` bundle.

The controlled tasks currently test sparse XOR and an 8-token/8-symbol first-token prediction rule. They establish optimization and algorithmic generalization for those rules only. They do not measure language competence, long contexts, multi-turn consistency, MPF predictions, or capacity scaling. The small model's trainable count is 2,824 for the default sequence configuration; the XOR classifier has 770. The 10,795,008-parameter byte-level Transformer in `research/modelify/own_lm.py` remains a separate from-scratch research baseline, not the native architecture.

## Training, tensors, hardware, data, and benchmarks

The native probe uses Julia `Array{Float32}` and hand-written CPU loops/matrix products. No GPU execution is implemented or demonstrated by this module. `research/split_weights/src/SplitWeights.jl` partitions weight storage for CPU use; partitioning is not accelerator execution. The model checkpoint uses Julia `Serialization`; the pre-existing Transformer checkpoint is a separate Python/PyTorch artifact and is not interchangeable.

Dataset generation is currently synthetic and task-specific in the probe; `research/modelify/modelify.jl` provides a deterministic program/interpreter trace experiment, while `research/modelify/own_lm.py` has the source/documentation text baseline. These are distinct datasets and must not be conflated. A provenance/licensing-aware, deduplicated conversational corpus pipeline and leakage-resistant unified benchmark are **MISSING**. Parameter/data/context scaling runner, comparable Transformer task results, Julia inference adapter, and native model resume/telemetry schema are **INCOMPLETE**.

## Immediate engineering gates

1. Validate sequence gradients numerically, not only ring tap gradients.
2. Implement and measure full integer model inference against the exact C conversion/rounding and loader contract, or explicitly keep integer execution as a kernel-only probe.
3. Add reproducible before/after metrics, throughput, memory, checkpoint reload and resume tests.
4. Compare native and Transformer models on exactly shared train/validation/test examples at documented parameter counts.
5. Exercise increasing data diversity and context length; record failures as outcomes.
6. Add a fail-closed Julia engine adapter that consumes only authorized context and returns predictions/telemetry; keep production dispatch and permissions deterministic until held-out evidence supports any opt-in use.
