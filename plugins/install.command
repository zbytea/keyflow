#!/bin/zsh
set -eu
cd "${0:A:h}/.."
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
command -v codex >/dev/null || { echo "Install Codex CLI first."; exit 1; }
./plugins/build.sh
codex plugin marketplace add "$PWD/.build/keyflow-market"
codex plugin add keyflow@keyflow-local
codex mcp get keyflow --json
echo 'Click the green Keyflow button near the upper-right corner of your Codex chat to open the floating player.'
