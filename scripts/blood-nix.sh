#!/usr/bin/env bash
# Runs `blood ARGS...` with Clang and lld from a one-off nix shell (nothing is installed).
# On a machine with Clang 16+ already on PATH you can call `blood` directly.
set -euo pipefail
nix=$(command -v nix || echo /run/current-system/sw/bin/nix)
exec "$nix" shell nixpkgs#clang nixpkgs#lld -c bash -c 'export BLOOD_CC=$(command -v clang); exec blood "$@"' _ "$@"
