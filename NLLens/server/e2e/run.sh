#!/usr/bin/env bash
# The app's code and the server's code, together. No keys, no accounts, and no
# internet beyond fetching swift-crypto the first time.
set -euo pipefail
cd "$(dirname "$0")"

swift build --quiet
PORT="${PORT:-8790}"
FAKE=1 PORT="$PORT" node --no-warnings ../dev.js &
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT
for _ in $(seq 50); do curl -fs "http://127.0.0.1:$PORT/health" >/dev/null && break; sleep 0.1; done
"$(swift build --show-bin-path)/e2e" "http://127.0.0.1:$PORT"
