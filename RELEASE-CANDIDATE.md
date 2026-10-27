# JL Engine / SparkByte Omni: Linux x86_64 Release Candidate

Built from the active working tree on 2026-10-25. This is a source package, not a compiled binary installer.

## Install and run

1. Extract the archive.
2. Open a terminal in the extracted JL_Engine-SB.Omni directory.
3. Run ./install.sh.
4. Run ./sparkbyte.sh or ./sparkbyte.sh --no-browser.
5. On first launch, enter your own OpenRouter API key in the setup wizard, choose a model ID, and test the connection. You can also set up a local Ollama endpoint in Settings.
6. Confirm the launcher reports a healthy engine, then open http://127.0.0.1:8081.

The installer prefers Julia 1.12.6 when that Juliaup channel is available, creates a package-local Python environment, installs the Playwright Chromium browser, and instantiates/precompiles Julia dependencies. Existing .env files are preserved.


## First-run provider setup

- The local web UI prompts for an OpenRouter key when no key is configured.
- The key is sent to the local engine configuration endpoint and stored in the installation's `.env`; the installer creates that file with owner-only permissions.
- The key is not stored in browser local storage or included in the source archive. Do not share the key or enable remote access to the setup UI.
- The wizard tests the provider connection and refreshes the model catalog. OpenRouter requests can incur usage charges.
- Users can defer setup and configure a provider later in Settings.

## Verification completed on 2026-10-25

- Installer preflight: passed.
- Installer dependency installation and Julia precompile: passed using Julia 1.12.6 and Python 3.14.8.
- Full Julia test suite: 538 assertions across 46 test sets passed, including local Playwright extraction and browser isolation.
- Live engine startup: passed; startup health scanner reported 0 errors and 0 warnings.
- Live HTTP checks: SparkByte UI and /health returned HTTP 200.
- Live A2A checks: agent card and A2A /health returned valid responses.
- Live local tool dispatch: get_os_info completed successfully and reported Linux x86_64 / Julia 1.12.6.
- Temporary live-smoke engine was stopped; ports 8081 and 8082 were clear afterward.
- Package archive extraction and preflight passed from a temporary extraction.
- First-run OpenRouter wizard: browser smoke tests passed for visibility, password input, save/test/model-refresh flow (mocked provider response), deferral, and absence of JavaScript errors. No real provider key was submitted.
- `.env` permission regression: configuration tests passed, including owner-only `0600` mode after atomic updates.
- First-run OpenRouter wizard: browser smoke test passed (modal visibility, password input, defer action, no browser JavaScript errors). The provider key itself was not submitted during this smoke test.

## Release limits

- This archive targets Linux x86_64 first. macOS is not yet clean-machine validated.
- The legacy Windows batch installer has not been validated as a clean-machine release path.
- Docker is not installed on the build host, so the Docker image was not built or tested here.
- No model-backed end-to-end response was sent during this validation, to avoid making an unapproved provider call or incurring possible API cost.
- This candidate was built from a working tree with local edits. It is not a signed release and does not claim a clean Git commit.

Do not advertise universal cross-platform readiness until those remaining release checks pass.
