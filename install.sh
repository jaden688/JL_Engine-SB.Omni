#!/usr/bin/env bash
# First-run installer for JL Engine / SparkByte Omni on Linux and macOS.
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

CHECK_ONLY=0
[[ "${1:-}" == "--check-only" ]] && CHECK_ONLY=1

fail() { printf '\n[ERROR] %s\n' "$*" >&2; exit 1; }
info() { printf '\n[JL Engine] %s\n' "$*"; }

command -v julia >/dev/null 2>&1 || fail "Julia 1.12+ is required. Install Julia from https://julialang.org/downloads/ and rerun ./install.sh"
command -v python3 >/dev/null 2>&1 || fail "Python 3 is required for the Playwright browser bridge."
command -v curl >/dev/null 2>&1 || fail "curl is required by the launcher health check."
[[ -f Project.toml && -f Manifest.toml && -f sparkbyte.jl ]] || fail "Required engine files are missing. Run this installer from the complete JL Engine package."

# The checked-in manifests were generated with Julia 1.12.6. Prefer that
# exact Juliaup channel when available to avoid manifest-version drift.
JULIA_CMD=(julia)
if julia +1.12.6 --version >/dev/null 2>&1; then
  JULIA_CMD=(julia +1.12.6)
fi
JULIA_VERSION="$("${JULIA_CMD[@]}" -e 'print(VERSION)')"
python3 - "$JULIA_VERSION" <<'PYVER'
import sys
parts = tuple(int(p) for p in sys.argv[1].split(".")[:2])
if parts < (1, 12):
    raise SystemExit(f"[ERROR] Julia 1.12+ required; found {sys.argv[1]}")
PYVER
if [[ "$JULIA_VERSION" != "1.12.6" ]]; then
  info "Warning: manifests target Julia 1.12.6; Julia $JULIA_VERSION will be used because the pinned Juliaup channel is unavailable."
fi
PYTHON_VERSION="$(python3 -c 'import sys; print(".".join(map(str, sys.version_info[:3])))')"
python3 - <<'PYVER'
import sys
if sys.version_info < (3, 10):
    raise SystemExit(f"[ERROR] Python 3.10+ required; found {sys.version.split()[0]}")
PYVER
info "Detected Julia $JULIA_VERSION and Python $PYTHON_VERSION."

if [[ "$CHECK_ONLY" == 1 ]]; then
  for f in Project.toml Manifest.toml BYTE/Project.toml BYTE/Manifest.toml requirements.docker.txt scripts/playwright_interact.py .env.example sparkbyte.sh; do
    [[ -f "$f" ]] || fail "Package file missing: $f"
  done
  [[ ! -e .env ]] || info "Existing .env found; it will be preserved."
  info "Package preflight passed. No files or dependencies were changed."
  exit 0
fi

if [[ ! -e .env ]]; then
  [[ -f .env.example ]] || fail ".env.example is missing; cannot create a safe starting configuration."
  cp .env.example .env
  chmod 600 .env
  info "Created .env from .env.example. Existing credentials are never overwritten."
else
  info "Keeping existing .env unchanged."
fi

if [[ ! -x .venv/bin/python ]]; then
  info "Creating isolated Python environment at .venv/"
  python3 -m venv .venv || fail "Could not create .venv. Install your OS Python venv package and rerun."
fi
export PATH="$ROOT/.venv/bin:$PATH"
export JULIA_PYTHONCALL_EXE="$ROOT/.venv/bin/python"

info "Installing the engine's bounded runtime Python dependencies."
python -m pip install --upgrade pip
python -m pip install -r requirements.docker.txt

info "Installing Playwright Chromium for real browser automation."
python -m playwright install chromium

info "Resolving and precompiling the locked Julia project. First run can take several minutes."
"${JULIA_CMD[@]}" --project=. -e 'using Pkg; Pkg.instantiate(); Pkg.precompile()'

chmod +x sparkbyte.sh
info "Installation steps completed."
printf '\nNext steps:\n  1. Start SparkByte with: ./sparkbyte.sh\n  2. On first launch, enter your own OpenRouter key in the local setup wizard, or configure a local provider in Settings.\n  3. The launcher waits for /health before opening the UI. Use ./sparkbyte.sh --no-browser to keep the browser closed.\n'
