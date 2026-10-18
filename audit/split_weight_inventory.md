# Split-Weight and Tensor Operation Inventory

## Scope and method

The 79 repositories visible through GitHub on 2026-10-15 were cloned read-only under `research/repos/`; `audit/repo_inventory.csv` records default branch, branch names, default commit SHA, language, SPDX status, candidate license files, tracked-file count, and test status. Recursive tree paths were checked on all default branches. A keyword scan was run over source/document files on each default branch, then remote branch refs were scanned for unique trees with `weight`, `tensor`, `split`, `shard`, `quant`, `offload`, or `fusion` paths. This is path/source-term discovery, not a claim that every repository's full history or tests were exhaustively validated. There were 210 remote branch refs across 67 repositories with commits and 12 empty repositories with no branch commit.

## Candidates

| Repository/ref | Commit | Candidate files and blobs | Finding / status |
|---|---|---|---|
| `JL-Engine.NOW` `save/untracked-tools` | `7d467c122eea25d3c2069240b6e2e4c213a58cd1` | `JL_Engine now/research/tensor_fusion/tensor_fusion_probe.py` `54e47d1d192b833ac464ae0a82d2a94fb5747f29`; `intermediate_fusion_probe.py` `01333df45336f79d7acd02490f894c59d3751b48`; `README.md` `9c89c423d36d9ec5a6ce42ffb979cc0d162d0808` | Runnable activation-alignment/fusion probes, not weight splitting. Both ran from the source branch; the tested default model ID was absent offline, so local `distilgpt2` snapshot `2290a62682d06624634c1f46a6ad5be0f47f38aa` was passed explicitly. No code copied: source repository is All Rights Reserved and its Stage 1 input set includes `dotnet/JLEngine.*` files missing from this Julia base. |
| `jl-os` `master` | `3d45b2b5ce54abcbdb5b8f530654e6dbe73d11c0` | `train_export.py` `ef7261d607b56774378f2670facd09295f28fb62`; `train_multihead.py` `d3230263c9720011c9ba144a53e10ee406c66b80`; `train_nhit_qat.py` `fa7f61775e198f82a075229adc9b6eb510612fc3`; `train_nhit.py` `e2a4af29f3690a360be5898fce22fedf40ea8563`; `freeze_corpus.py` `50f31ad103a3be7db3d0c7290cda11af99dbaf26`; `export_multihead.py` `02ac43f37862e853cc23c584569da178a20d5e9c`; `nhit_weights_aligned.h` `dd30158fce5ebebfd931b569fbcd8454738d3293` | Actual NHIT training, QAT, multi-head, integer export and C scoring. Multi-head parameters are trained/exported as one model layout; no split/reassemble adapter or distributed execution is present. No repository license file was found. Not imported; model claims not reproduced in this audit. |
| `cpu-npu-coupling` `master` | `c3ff45ce2a5d828f9b7e0b0855522c9c2d728925` | `harness/run_experiment.py` `1fc5f716a43a9060eb71fbfe44c5158e5a1355f5`; `analysis/lockin.py` `275eb12bb92b7b65e151d4c6cf90641344c3fb2a`; `README.md` `82d988512f7a8389e90bbb4ca7175ea61fdf0389` | Hardware-coupling bench. Its README says the Ryzen AI/XDNA 2 execution provider is not installed and current Track A uses DirectML on the Radeon iGPU. Not evidence of NPU model execution or split weights. No repository license file found; not imported. |
| `jl-wave-fabric` `main` | none | no tracked tree | Empty repository; no implementation. |
| `flowforge_proxy` `origin` | `dffe9a587f7080707ee6bd694200932f975148a1` | `frontend/src/components/stream/SplitInspector.tsx` | UI inspector only; no tensor/model partition implementation. |
| `JL_AI` `main` | `f6905f721ebd17a7a20bfc3b5c3d2fe6a591bbeb` | `scripts/quant_oracle.py` `94ec677ece20ca5871bbc91328cf7c3978736620`; `scripts/test_quant_client.py` `b9b8b57cbbc4f65b7446f7dd352f7fd64927f135` | Financial sentiment agent and client, unrelated to weight quantization or splitting. |

The all-branch tree scan found the `JL-Engine.NOW` fusion experiment only on `save/untracked-tools`; `JL-Engine.NOW` default `master` has no `research/tensor_fusion` tree. In `jl-os`, “split” also appears for corpus train/validation slicing; that is not weight partitioning. No verified weight-splitting or reversible shard/reassembly implementation was found in the account inventory.

## Reproduced tensor-fusion receipts

Environment: system Python 3.12.10, PyTorch 2.11.0+cu128, Transformers 5.13.1, NVIDIA GeForce RTX 4050 Laptop GPU (6,438,780,928 bytes). `HF_HUB_OFFLINE=1` and `TRANSFORMERS_OFFLINE=1` were set. Both models remained frozen. GPT-2 had 124,439,808 parameters; cached `distilgpt2` had 81,912,576.

| Probe | Calibration/evaluation input SHA-256 | Held-out NLL comparison | Mechanism/device result |
|---|---|---|---|
| Stage 0 final hidden | `bcd1963c1d8f625aa60c387db0eb353a017f9ebe0893e25cbf7fba44eb659b38` / `0c33ee16f04ce8dc93b3659eb558be1f017a6ff588cbc67f1b48b9efc52f7c29` | GPT-2 2.55756; selected native-logit 2.50416; selected hidden 2.48494 | 24 calibration / 12 evaluation blocks, sequence 128; 7.27 s; peak 1,061.6 MiB. Final hidden fusion precedes a linear head, so this is not nonlinear hidden interaction. |
| Stage 1 intermediate | `3e9823e449d0948eeaa8978fba30af7f5f508ebf11d3c4ff98aa3d61ad052f1c` / `52b3f4eb1de61ca493ab4752618fa9260655d7b8b4848c50e9fda8e0844730d8` | GPT-2 2.96747; native-logit 2.90967; same-head linear 2.89372; selected intermediate 2.95452; shuffled-B 3.22666 | 24 calibration / 16 evaluation blocks, sequence 128; 7.14 s; peak 1,302.5 MiB. Nonlinear fused activation affects later GPT-2 blocks; both activation gradients are nonzero and no foundation parameter has gradients. No statistically supported held-out quality advantage; output ensembles scored better. |

The default `distilbert/distilgpt2` identifier failed cache-only loading. The successful rerun used cached `distilgpt2`; its model snapshot commit is recorded above. Treat this as a receipt for that exact local artifact, not an exact reproduction of the upstream default model identifier or README result.
