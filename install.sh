#!/usr/bin/env bash
# Installs pupillary for the person running it, on this Mac: builds it with SwiftPM, puts the binary in ~/.local/bin,
# and loads a LaunchAgent that keeps it running (through stroma's launchd-agent.sh). Run it on the Mac itself.
#   PUPILLARY_LABEL=com.example.pupillary bash install.sh               install or reinstall
#   PUPILLARY_LABEL=com.example.pupillary bash install.sh --uninstall   stop it, remove the agent and the binary
# PUPILLARY_LABEL (required) names the LaunchAgent, in reverse-DNS form of your own.
# PUPILLARY_LOG (optional) is the log file; default ~/Library/Logs/pupillary.log.
# STROMA_DIR (optional) is where stroma is. Otherwise it is found beside this folder (../stroma) or where Swift Package
# Manager fetched it (.build/checkouts/stroma).
set -eu
here="$(cd "$(dirname "$0")" && pwd -P)"
label="${PUPILLARY_LABEL:-}"
[ -n "$label" ] || { echo "✗ set PUPILLARY_LABEL to a LaunchAgent label of your own, e.g. com.example.pupillary" >&2; exit 2; }
log="${PUPILLARY_LOG:-$HOME/Library/Logs/pupillary.log}"
bin="$HOME/.local/bin/pupillary"
find_agent() {
    for d in "${STROMA_DIR:-}" "$here/../stroma" "$here/.build/checkouts/stroma"; do
        [ -n "$d" ] && [ -f "$d/launchd/launchd-agent.sh" ] && { echo "$d/launchd/launchd-agent.sh"; return 0; }
    done
    return 1
}
if [ "${1:-}" = --uninstall ]; then
    agent="$(find_agent)" || { echo "✗ stroma's launchd-agent.sh not found (set STROMA_DIR): nothing removed" >&2; exit 1; }
    bash "$agent" uninstall "$label"; rm -f "$bin"
    echo "  its settings and learned state stay in ~/.config/brightness-by-power*.json"; exit 0
fi
out=$(swift build -c release --package-path "$here" 2>&1) ||
    { printf '%s\n' "$out" | grep -E 'error:' >&2; echo "✗ the build failed: nothing installed" >&2; exit 1; }
agent="$(find_agent)" || { echo "✗ stroma's launchd-agent.sh not found (set STROMA_DIR): nothing installed" >&2; exit 1; }
mkdir -p "$(dirname "$bin")"
cp "$here/.build/release/pupillary" "$bin.new" && mv -f "$bin.new" "$bin"
bash "$agent" install "$label" --keep-alive --throttle 10 --log "$log" -- "$bin"
