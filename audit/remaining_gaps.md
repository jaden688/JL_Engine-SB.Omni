# Remaining Gaps and Evidence Boundaries

This is an audit/integration branch, not a production-ready declaration. The target baseline passed 67/67 assertions; the branch suite passed 78/78 after adding optional split-weight CPU reference tests. The account inventory is complete for the 79 repositories visible on 2026-10-15, but source validation and tests are not exhaustive for every repo.

## Not implemented or not verified

- MPF agent-as-application: Existing profile loading supports identity/behavior and runtime selection concepts, but there is no versioned executable capsule import/export, migration layer, portable tool contract, secret-store reference flow, endpoint declaration contract, or clean-process restore proof. docs/MPF_AGENT_CAPSULE.md is a proposed transport contract only; its fixture is illustrative, not a supported runtime export.
- Per-agent API/security: Candidate upgrades/AgentAPI.jl is unwired, calls missing process_turn, and checks IPs without token authentication. No registration/route isolation/concurrency/auth/shutdown/reload tests exist. No API was exposed or remote action performed.
- Backend/telemetry equivalence: No stub/OpenRouter/Ollama same-turn comparison, token accounting parity, redacted event envelope, trace replay, or live OpenRouter request was run. No key was read or printed.
- Tool and host permissions: Existing tools and forged registry need a unified versioned permission contract and operator-consent enforcement tests. This audit did not run privileged tools or enable unsafe defaults.
- Knowledge provenance: Julia AutoIngest and JulianMetaMorph code paths were compared, but a unified indexed record schema, provenance search result, sanctioned skill promotion, and restart persistence were not implemented.
- Portability: No capsule export/import between clean processes; no secret resolution, model artifact bundle, or destination authorization test.
- Research integration: No upstream weight-splitting implementation was found in scanned default/branch trees. New research/split_weights/ is a CPU mathematical reference, not parallel or accelerator inference. Tensor fusion was tested separately from .NET source branch and not imported. No GPU/NPU weight execution, 6 GiB VRAM large-model test, accuracy study, or cross-model alignment claim is established.
- Other repos: Metadata/path scan covered 79 entries. Most non-priority projects received static inventory only; repo-specific tests and full history review were not run. SPDX NOASSERTION is not proof of license permission. Twelve repositories had no commit/tree on their default refs.
- Release: No commit, remote push, deployment, broad API smoke test, Python adapter suite, .NET suite, concurrency stress, red-team permission tests, or operator quick-start validation was completed.

## Required follow-up gates

Implement capsule schema validation and v5/v6 migration only with a clearly licensed authoritative schema; create fixtures for SparkByte, Slappy, and Balthazar and assert all non-persona fields and agent-ID state isolation. Replace brittle API integration with lifecycle wiring and bearer auth, then test route isolation, concurrency, shutdown, and restoration. Unify tool permissions and telemetry before exposing remote control. Reproduce candidate research with fixed artifacts, same-path baselines, deterministic output, memory/latency/throughput measures, and explicit device verification. Update this file when each gate has a concrete receipt.
