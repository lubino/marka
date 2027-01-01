#!/usr/bin/env bash
# Launch a built Marka.app, open a file while only the untouched "Untitled" window is open, and fail
# if the app is gone afterwards. Unit and UI tests cannot do this: AppKit opens documents only in a
# real app bundle.
#   ./scripts/smoke-test.sh [Marka.app]
set -euo pipefail

APP="$(cd "${1:-build/Marka.app}" && pwd)"
DIR="$(mktemp -d)"
PID=""
cleanup() {
    [[ -n "$PID" ]] && kill "$PID" 2>/dev/null || true
    rm -rf "$DIR"
}
trap cleanup EXIT

if pgrep -x Marka >/dev/null; then
    echo "error: Marka is already running; quit it first" >&2
    exit 2
fi
fail() {
    echo "FAIL: $1" >&2
    [[ -n "${GITHUB_ACTIONS:-}" ]] && echo "::error title=Smoke test::$1"
    exit 1
}

open -n "$APP"
for _ in $(seq 1 30); do
    PID="$(pgrep -x Marka || true)"
    [[ -n "$PID" ]] && break
    sleep 0.5
done
[[ -n "$PID" ]] || fail "Marka did not start"
sleep 4
kill -0 "$PID" 2>/dev/null || fail "Marka quit right after launch"

for i in 1 2 3; do
    printf '# File %s\n\nText\n' "$i" > "$DIR/file$i.md"
    open -a "$APP" "$DIR/file$i.md"
    sleep 3
    [[ "$(pgrep -x Marka || true)" == "$PID" ]] || fail "Marka crashed after opening file $i"
done
echo "OK: Marka opened 3 files and is still running"
