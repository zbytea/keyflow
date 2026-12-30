#!/bin/zsh
set -eu
cd "${0:A:h}/../.."
export CLANG_MODULE_CACHE_PATH="${TMPDIR:-/private/tmp}/keyflow-swift-modules"
mkdir -p .build
flags=()
if grep -q 'let snapshotLabel:' Sources/Patch.swift; then flags+=(-D SNAPSHOT_LABEL); fi
swiftc -target "$(uname -m)-apple-macosx13.0" "${flags[@]}" Sources/{Resize,Theme,WaitingView,CodeView,Watcher,Patch}.swift \
    plugins/server/{FloatBridge,ProjectCatalog}.swift plugins/floating/{FloatController,FloatWindow,FloatPlayer}.swift \
    plugins/tests/Floating.swift -o .build/test-float
.build/test-float
