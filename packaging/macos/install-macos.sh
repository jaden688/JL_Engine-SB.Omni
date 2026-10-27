#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
info(){ printf '\n[JL Engine] %s\n' "$*"; }
fail(){ printf '\n[JL Engine] ERROR: %s\n' "$*" >&2; exit 1; }
[[ "$(uname -s)" == Darwin ]] || fail 'This installer is for macOS.'

if ! command -v juliaup >/dev/null 2>&1; then
  info 'Installing Juliaup from the official Julia installer...'
  curl -fsSL https://install.julialang.org -o "${TMPDIR:-/tmp}/jl-juliaup-install.sh"
  sh "${TMPDIR:-/tmp}/jl-juliaup-install.sh" -y
  export PATH="$HOME/.juliaup/bin:$PATH"
fi
command -v julia >/dev/null 2>&1 || fail 'Juliaup did not install Julia. Install Julia from https://julialang.org/downloads/ and retry.'
if ! julia +1.12.6 --version >/dev/null 2>&1; then
  info 'Installing the Julia 1.12.6 channel required by the lockfile...'
  juliaup add 1.12.6
fi

if ! command -v python3 >/dev/null 2>&1; then
  if command -v brew >/dev/null 2>&1; then
    info 'Installing Python with Homebrew...'
    brew install python
  else
    open 'https://www.python.org/downloads/macos/' || true
    fail 'Python 3.10+ is required. Install it from the opened official page, then launch JL Engine again.'
  fi
fi
python3 -c 'import sys; assert sys.version_info >= (3,10), "Python 3.10+ required"' || fail 'Python 3.10+ is required.'
if [[ ! -f .env ]]; then cp .env.example .env; chmod 600 .env; info 'Created local .env; existing settings are never overwritten.'; fi
if [[ ! -x .venv/bin/python ]]; then python3 -m venv .venv || fail 'Could not create Python venv. Install Python with venv support and retry.'; fi
export PATH="$ROOT/.venv/bin:$HOME/.juliaup/bin:$PATH"
export JULIA_PYTHONCALL_EXE="$ROOT/.venv/bin/python"
export SPARKBYTE_SKIP_PKG_INSTANTIATE=1
info 'Installing runtime Python dependencies...'
python -m pip install -r requirements.docker.txt
python -m playwright install chromium
info 'Preparing locked Julia dependencies...'
julia +1.12.6 --project=. -e 'using Pkg; Pkg.instantiate(); Pkg.precompile()'
info 'Install complete. Launch SparkByte again to open its local interface.'
