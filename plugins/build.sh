#!/bin/zsh
set -eu
cd "${0:A:h}/.."
export CLANG_MODULE_CACHE_PATH="${TMPDIR:-/private/tmp}/keyflow-swift-modules"
market="$PWD/.build/keyflow-market"
plugin="$market/plugins/keyflow"
mkdir -p "$market/.agents/plugins" "$plugin/bin"
cp plugins/marketplace.json "$market/.agents/plugins/"
cp -R plugins/codex/ "$plugin/"
flags=()
if grep -q 'let snapshotLabel:' Sources/Patch.swift; then flags+=(-D SNAPSHOT_LABEL); fi
swiftc -O -target "$(uname -m)-apple-macosx13.0" "${flags[@]}" Sources/{Watcher,Patch}.swift plugins/server/*.swift -o "$plugin/bin/keyflow.new"
swiftc -O -target "$(uname -m)-apple-macosx13.0" "${flags[@]}" \
    Sources/{Resize,Theme,WaitingView,CodeView,Watcher,Patch}.swift \
    plugins/server/{FloatBridge,ProjectCatalog}.swift plugins/floating/*.swift -o "$plugin/bin/KeyflowFloat.new"
mv -f "$plugin/bin/KeyflowFloat.new" "$plugin/bin/KeyflowFloat"
mv -f "$plugin/bin/keyflow.new" "$plugin/bin/keyflow"
{ sed '/^<script src=/d' plugins/ui/player.html; echo "<script>"; cat plugins/ui/player.js; echo "</script></body></html>"; } > "$plugin/bin/player.html"
# Local Codex versions differ in how they resolve a plugin-relative command.
# Bind the executable to this checkout, independent of the chat's working directory.
plutil -replace mcpServers.keyflow.command -string "$plugin/bin/keyflow" "$plugin/.mcp.json"
plutil -convert json "$plugin/.mcp.json"
echo "$market"
