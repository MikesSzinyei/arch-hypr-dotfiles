#!/bin/sh
# Close fuzzel only if the cursor is outside its layer surface
L=$(hyprctl layers -j | jq -c '[.[].levels[][] | select(.namespace=="launcher")][0]')
[ "$L" = "null" ] && exit 0
C=$(hyprctl cursorpos -j)
inside=$(jq -n --argjson l "$L" --argjson c "$C" \
  '($c.x >= $l.x and $c.x <= $l.x + $l.w and $c.y >= $l.y and $c.y <= $l.y + $l.h)')
[ "$inside" = "false" ] && pkill fuzzel
exit 0
