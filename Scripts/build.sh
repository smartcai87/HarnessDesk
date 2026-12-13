#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
args=(--cache-path .build/cache --config-path .build/config --security-path .build/security)
swift build "${args[@]}" -c "${1:-debug}"
