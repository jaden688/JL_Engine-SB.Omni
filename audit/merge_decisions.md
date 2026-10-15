# Merge Decisions

Snapshot: 2026-10-15. Target: jaden688/JL_Engine-SB.Omni, base/default main commit 9bd604e1fcee7eb40f462734d2e8d492e5ad3886. Integration branch: integration/github-harvest-20261015. The verified local changes are recorded in two commits on this branch; there is no remote push or deployment. Source identifiers and scan status are in repo_inventory.csv.

## Accepted

| Change | Provenance | Reason and destination | Validation |
|---|---|---|---|
| New optional Julia split-weight CPU reference | Authored in integration branch; no upstream source copied | research/split_weights/ defines contiguous balanced row shards, metadata checks, reassembly, and serial output-shard multiply. Kept outside src/JLEngine/ because no upstream weight-splitting implementation was verified. | test/test_split_weights.jl: 11 assertions; current full Pkg.test(): 176/176; 512x512 benchmark recorded in split-weight architecture doc. |
| Draft MPF capsule transport boundary | Authored in integration branch using existing JSON3 dependency | src/JLEngine/Capsule.jl builds capsules with full caller-supplied MPF profiles and performs structural validation plus JSON encode/decode. It does not activate endpoints, resolve secrets, import to a running engine, or restore state. | test/test_mpf_capsule.jl: 14 assertions; current full Pkg.test(): 176/176; example separately passes JSON Schema validation. |
| MPF profile compatibility and process-state isolation | Authored against target profiles and host runtime | src/JLEngine/MPF.jl wraps legacy unversioned profiles in jl-mpf-runtime/v1 without dropping fields; v5/v6 are rejected pending authoritative migration rules. src/JLEngine/Core.jl stores mutable behavior, aperture, rhythm, modulation, gait, stability, and dynamic-weight state by registered agent name. Tool family IDs are emitted as declaration-only contracts with operator-approval requirements when I/O schemas are absent. | SparkByte/Slappy/Balthazar compatibility tests: 52 assertions; agent-switch isolation tests: 32 assertions; current full suite: 176/176. |
| Audit and research documentation | Authored from read-only repository and branch inspections | audit/, docs/, and research/tensor_fusion/ source pointer preserve source SHA/blob/license and evidence without copying restricted implementation. | Evidence separated from tests and gaps. |

## Rejected or deferred

| Candidate | Source commit/path | Decision |
|---|---|---|
| JL_AI replacement Core.jl / MPF.jl | f6905f721ebd17a7a20bfc3b5c3d2fe6a591bbeb, src/JLEngine/Core.jl, src/JLEngine/MPF.jl | Reject as winner: README blobs match, but source blobs diverge. JL_AI removes MPF state resolution/sampling behavior and changes signal scorer construction. Target host code wins; no filename-based overwrite. |
| JL_AI Agent API | Same commit, upgrades/AgentAPI.jl, upgrades/AgentAPI_Integration.jl | Defer integration: endpoint calls process_turn while target core has run_turn!, lacks credential auth, is not wired, and integration relies on text replacement. AgentAPI blob is identical to target copy. |
| MPF Open Standard schemas | 19830efa5fde115c64c56ca5d5a9c29eeaee9929, schema/mpf-v5.json, schema/mpf-v6.json | Do not copy: all schema copies share one blob and the v6 file still identifies/version-consts itself as v5. Repository uses PolyForm Noncommercial 1.0.0. Create independent transport fixture and document migration gap. |
| JulianMetaMorph quarry/forge | e03386490977c539467ed3165dedbad7a639ff90, src/julian_metamorph/ | No duplicate import: target nested quarry and forge sources match standalone blobs. Adapter and license review remain open. |
| .NET fusion probes | JL-Engine.NOW branch save/untracked-tools, 7d467c122eea25d3c2069240b6e2e4c213a58cd1, JL_Engine now/research/tensor_fusion/ | Preserve as source pointer and run receipt only. License is all rights reserved; Stage 1 expects absent .NET corpus files. It is activation fusion, not weight splitting. |
| jl-os training/export | 3d45b2b5ce54abcbdb5b8f530654e6dbe73d11c0, train_multihead.py, train_nhit_qat.py, export_multihead.py | Separate research: quantized/multi-head architecture, not reversible weight partitions; no repository license file found. No copy. |
| cpu-npu-coupling harness | c3ff45ce2a5d828f9b7e0b0855522c9c2d728925, harness/run_experiment.py | No copy; no license file found and inspected README says NPU execution provider is absent. DML iGPU is not NPU execution. |
| JL_Engine-local-v2 / JL-Cog-Engine Python runtimes | 439c027ea225f54bb86066742a148ed7265e5996 / 50a2eebd024dfd8a4d9ec89c179f59af52da0bd4 | No wholesale runtime import. Preserve as potential external adapter candidates; quest test expectation around unsafe tools needs review. |
| Other account repositories | See repo_inventory.csv | No source passed a verified compatibility, licensing, and test bar for import in this pass. Empty repos remain empty. |

## Integration risks

The source endpoint is over a shared engine, not isolated per-agent inference. Existing Julia and .NET loops both set 30 tool iterations and 4 repeat calls, but their repeat thresholds differ: Julia stops at streak >= 4, while the inspected C# check stops after > 4. Keep current host behavior pending parity fixtures. No license-unverified external code was copied.


