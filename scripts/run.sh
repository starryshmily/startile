#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build.sh "${1:-release}"
pkill -x Startile 2>/dev/null && sleep 0.5 || true
open build/Startile.app
