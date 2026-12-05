#!/usr/bin/env bash

declare -A apps
data_home=${XDG_DATA_HOME:-"$HOME/.local/share"}
IFS=: read -r -a data_dirs <<< "${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
data_dirs+=("$data_home" /var/lib/flatpak/exports/share "$data_home/flatpak/exports/share")

# Collect app names and desktop file IDs for the launcher.
for dir in "${data_dirs[@]}"; do
    while IFS= read -r -d '' file; do
        grep -q '^NoDisplay=true' "$file" && continue
        name=$(grep -m1 '^Name=' "$file" | cut -d= -f2-)
        desktop_id=${file#"$dir/applications/"}
        [[ -n $name ]] && apps["$name"]=${desktop_id//\//-}
    done < <(find "$dir/applications" -name '*.desktop' -print0 2>/dev/null)
done

choice=$(printf '%s\n' "${!apps[@]}" | sort -u | fuzzel --dmenu --prompt '> ')
[[ -n $choice ]] || exit 0

if [[ -n ${apps[$choice]:-} ]]; then
    exec gtk-launch "${apps[$choice]}"
fi

# Free text uses Firefox's default search engine.
exec firefox --search "$choice"
