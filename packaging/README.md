# Desktop packaging

The release workflow builds artifacts on native GitHub-hosted runners:

- Windows x64: per-user Inno Setup installer (`.exe`) with Start Menu and optional desktop shortcuts. First launch installs Julia/Python dependencies, then opens the local UI.
- macOS: `.app` launcher, `.dmg`, and `.zip`. Mutable files and dependencies live in `~/Library/Application Support/JL Engine`, not inside `/Applications`.
- Linux x86_64: source archive plus SHA-256 file.

Push a version tag such as `v0.1.0` after the required source files and packaging changes are committed. The workflow validates the clean payload, builds all platforms, and publishes the artifacts to a GitHub Release. `workflow_dispatch` builds downloadable CI artifacts without publishing a release.

## Important release limits

- Windows and macOS installers are not yet built or tested on physical target systems. The first successful native CI build is the next verification gate.
- The macOS app is unsigned and not notarized. Gatekeeper may warn; public distribution should add Apple Developer ID signing and notarization secrets before claiming a polished install experience.
- The Windows installer is not Authenticode-signed yet. SmartScreen may warn. Add a trusted code-signing certificate before broad distribution.
- A first-run OpenRouter request can incur charges. The app asks for each user's own key; no provider key belongs in the package.
- The engine must remain bound to localhost unless authentication is implemented and reviewed.
- CI builds only files committed to the source revision. Never commit `.env`, runtime databases, logs, session data, `.venv`, or browser profiles.
