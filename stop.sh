#!/usr/bin/env bash
# stop.sh — stop the server and free the GPU memory. loom-serve finishes the device work it accepted first.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
. scripts/config.sh
if systemctl --user -q is-active "$UNIT"; then
    systemctl --user stop "$UNIT"
    echo "stopped $UNIT"
else
    systemctl --user reset-failed "$UNIT" 2>/dev/null || true
    echo "not running"
fi
