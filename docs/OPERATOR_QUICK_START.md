# Operator Quick Start (Audited Base)

This runbook records the repository documented local entry points; validate configuration for your checkout before use.

## Julia engine

From the repository root:

- julia --project=. sparkbyte.jl starts the Julia engine and local services.
- julia --project=. -e 'using Pkg; Pkg.test()' runs the Julia package tests.
- powershell -File scripts/smoke_endpoints.ps1 runs the repository endpoint smoke script when PowerShell and prerequisites are available.

The audited source defaults BYTE to 127.0.0.1:8081 and A2A to 127.0.0.1:8082. Do not expose either surface publicly without adding and verifying authentication and operator-approved network policy.

## MCP and container

- python mcp_server/server.py starts the MCP bridge in stdio mode.
- python mcp_server/server.py --http opts into its HTTP/SSE mode (documented port 8083).
- docker compose up --build builds and starts the configured services.

## Credentials and verification

Keep provider keys in operator-controlled environment/secret storage; never commit them or include them in agent capsules, traces, screenshots, or test output. No live OpenRouter request was made during this harvest. The 2026-10-15 baseline recorded 67/67 package assertions; the integration branch records 176/176 after adding split-weight, capsule, MPF compatibility, and state-isolation tests. See audit/baseline.md and audit/remaining_gaps.md for exact scope and unrun gates.
