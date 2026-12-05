#!/usr/bin/env bash

set -euo pipefail

WS1="${1:?Missing first workspace}"
WS2="${2:?Missing second workspace}"
TEMP=9999

[[ "$WS1" == "$WS2" ]] && exit 0

# Ensure temporary workspace is not occupied
if hyprctl -j workspaces |
    jq -e --argjson ws "$TEMP" \
        '.[] | select(.id == $ws)' >/dev/null; then
    notify-send "Workspace swap" "Workspace 9999 is occupied"
    exit 1
fi

# Get windows from each workspace
mapfile -t WINDOWS1 < <(
    hyprctl -j clients |
    jq -r --argjson ws "$WS1" \
        '.[] | select(.workspace.id == $ws) | .address'
)

mapfile -t WINDOWS2 < <(
    hyprctl -j clients |
    jq -r --argjson ws "$WS2" \
        '.[] | select(.workspace.id == $ws) | .address'
)

# Move workspace 1 windows to temporary workspace
for window in "${WINDOWS1[@]}"; do
    hyprctl dispatch "hl.dsp.window.move({ workspace = $TEMP, window = 'address:$window', follow = false })"
done

# Move workspace 2 windows to workspace 1
for window in "${WINDOWS2[@]}"; do
    hyprctl dispatch "hl.dsp.window.move({ workspace = $WS1, window = 'address:$window', follow = false })"
done

# Move original workspace 1 windows to workspace 2
for ((i=${#WINDOWS1[@]}-1; i>=0; i--)); do
    window="${WINDOWS1[i]}"
    hyprctl dispatch "hl.dsp.window.move({ workspace = $WS2, window = 'address:$window', follow = false })"
done
