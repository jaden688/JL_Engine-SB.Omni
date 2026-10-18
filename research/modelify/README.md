# Project Modelify

This directory contains the first executable program-to-model distillation baseline for the canonical JL Engine checkout.

The teacher is a deterministic, sandboxed integer program interpreter implemented in `modelify.jl`. Programs are short instruction sequences containing arithmetic, conditionals, nested branching, state updates, and composition. Each example records a 512-token execution input, the final output class, the final state class, and a trace checksum. The student is a Julia-native trainable model with a 40,960 x 256 sparse token embedding plus a dense 256 -> 512 -> 48 head. The embedding is position-aware (`position * token + value`) and is updated by explicit backpropagation; the total parameter count is above 10M while each minibatch touches only its active token rows.

## Reproduce

From the repository root:

```powershell
julia --project=. research/modelify/modelify.jl run --seed=20261016 --train=100000 --valid=10000 --test=10000 --steps=200 --batch=32 --checkpoint=research/modelify/artifacts/modelify-10m.chk
```

The default run generates the full requested splits, trains a real checkpoint for the requested number of optimizer steps, resumes once from that checkpoint, and writes `metrics.jsonl`, `metadata.toml`, and `scaling.jsonl` beside the checkpoint. `--steps` is intentionally explicit because the 10M sparse model can generate the dataset cheaply but dense head training time depends on host load.

Run a scaling probe after the baseline:

```powershell
julia --project=. research/modelify/modelify.jl scale --seed=20261016 --batch=8 --steps=2
```

This initializes and executes forward/backward probes for 10M, 25M, 50M, 100M, and 250M parameter configurations where memory permits. A configuration is only marked `executed` after a real forward and backward pass.

Generate the full deterministic teacher corpus with intermediate transitions:

```powershell
julia --project=. research/modelify/modelify.jl record --seed=20261016 --count=1000 --out=research/modelify/artifacts/teacher
```

The recorder writes `train.jsonl`, `valid.jsonl`, and `test.jsonl`. Train and validation draw from program IDs 1--240 with independent input combinations; test uses disjoint program IDs 241--320. Every record includes the program representation, inputs, initial state, each intermediate transition, final state, final output, checksum, success flag, and error field.

Train the first next-transition learner from the recorded corpus:

```powershell
julia --project=. research/modelify/transition.jl research/modelify/artifacts/teacher research/modelify/artifacts/transition.chk
```

The current 300-epoch CPU run trains on 5,558 transitions and evaluates held-out transitions. The latest measured test state accuracy was 11.65% versus 5.38% before training, and register-bucket accuracy was 9.38%; these are local transition metrics, not proof of full-program rollout fidelity.

## From-scratch generative model

`own_lm.py` is the first actual generative model path. It is a byte-level decoder-only causal Transformer initialized randomly. It does not import Ollama weights, Qwen/Gemma weights, a Hugging Face checkpoint, or any other pretrained model. The current configuration is 10,795,008 parameters: 384 hidden width, 6 attention heads, 6 decoder blocks, 1,536 feed-forward width, 256-byte vocabulary, and 128-token context.

```powershell
& C:\Users\J_lin\AppData\Local\hermes\hermes-agent\venv\Scripts\python.exe research/modelify/own_lm.py --steps 100 --batch 2 --context 128 --checkpoint research/modelify/artifacts/own-byte-lm-10m.pt
```

The executed CPU run used 86,948 corpus bytes from selected JL Engine source/docs, reduced validation loss from 5.623 to 3.197 in 100 steps, saved AdamW optimizer state, and recorded `pretrained_weights_loaded: false`. The sample remains poor because this is an early training probe on a small mixed corpus; it is evidence of the correct training path, not a claim of conversational quality.

Resume training with model and optimizer state:

```powershell
& C:\Users\J_lin\AppData\Local\hermes\hermes-agent\venv\Scripts\python.exe research/modelify/own_lm.py --steps 100 --resume research/modelify/artifacts/own-byte-lm-10m.pt --checkpoint research/modelify/artifacts/own-byte-lm-10m-next.pt
```

## Real conversational teacher/runtime

The canonical `JLEngine.Backends` registry now includes an `OllamaBackend`. It uses the native Ollama `/api/chat` endpoint by default, disables hidden reasoning for bounded chat probes, and accepts `OLLAMA_MODEL` (default `qwen3.5:4b`) and `OLLAMA_ENDPOINT` overrides. The manual harness `test/manual/test_ollama_engine_turn.jl` executed a full `run_turn!` through the deterministic JL Engine state pipeline and returned a generated reply from the local Qwen model. The installed local inventory also contains `gemma4:latest` (7.5B, Q4_K_M).

```powershell
julia --project=. test/manual/test_ollama_engine_turn.jl
```

## Evidence boundary

The existing `research/split_weights` implementation is CPU-only tensor partitioning and remains reusable as a reference for future Modelify weight loading; it does not establish GPU/NPU execution. The host has an RTX 4050, but this baseline does not claim CUDA support because the installed Julia/Python environment was not found to have a runnable accelerator backend. Live SparkByte inspection also returned an MCP SSE 404 during reconnaissance. These are recorded in the generated metadata rather than hidden.
