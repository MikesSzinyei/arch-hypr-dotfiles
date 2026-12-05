#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'HELP'
Használat: ./install.sh [kapcsolók]

  --dry-run                   Terv megjelenítése módosítások nélkül.
  --configs-only              Csak dotfile-ok másolása.
  --switch-greeter            Meglévő másik display manager cseréje a következő indításra.
  --wallpaper FÁJL             Saját, helyi kép a háttérhez.
  --weather HELY              Az időjárás helye, például Budapest.
  --reset-noctalia-overrides   Mentésbe helyezi a Noctalia korábbi GUI-beállításait.
  -h, --help                   Ez a súgó.
HELP
}

die() {
    printf 'Hiba: %s\n' "$*" >&2
    exit 1
}

dry_run=false
reset_noctalia=false
switch_greeter=false
configs_only=false
wallpaper_file=
weather=
while (( $# )); do
    case $1 in
        --wallpaper|--weather)
            (( $# >= 2 )) && [[ -n $2 && $2 != --* ]] || die "Hiányzó érték: $1"
            case $1 in
                --wallpaper) wallpaper_file=$2 ;;
                --weather) weather=$2 ;;
            esac
            shift ;;
        --dry-run) dry_run=true ;;
        --reset-noctalia-overrides) reset_noctalia=true ;;
        --configs-only) configs_only=true ;;
        --switch-greeter) switch_greeter=true ;;
        -h|--help) usage; exit 0 ;;
        *) die "Ismeretlen kapcsoló: $1" ;;
    esac
    shift
done

(( EUID != 0 )) || die 'Futtasd a saját felhasználóddal, sudo nélkül.'
[[ $weather != *[[:cntrl:]]* ]] || die 'Az időjárási hely vezérlőkaraktert tartalmaz.'
repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
temp_file=
work_dirs=()
system_backup=
cleanup() {
    if [[ -n $temp_file ]]; then rm -f -- "$temp_file"; fi
    if (( ${#work_dirs[@]} )); then rm -rf -- "${work_dirs[@]}"; fi
}
trap cleanup EXIT
for required in config/hypr/hyprland.lua config/hypr/wallpaper.jpg config/fuzzel/launcher.sh \
    config/noctalia/config.toml.in config/noctalia/archlinux-logo-white.png \
    config/noctalia/palettes/Hyprland.json; do
    [[ -r $repo_dir/$required ]] || die "Hiányos telepítőcsomag: $required"
done

if [[ -n $wallpaper_file ]]; then
    [[ -f $wallpaper_file && -r $wallpaper_file ]] || die "Nem olvasható: $wallpaper_file"
    wallpaper_file=$(realpath -- "$wallpaper_file")
    wallpaper_format=$(file -b --mime-type -- "$wallpaper_file")
    case $wallpaper_format in
        image/jpeg) wallpaper_name=wallpaper.jpg ;;
        image/png) wallpaper_name=wallpaper.png ;;
        image/webp) wallpaper_name=wallpaper.webp ;;
        *) die 'A háttérkép JPEG, PNG vagy WebP formátumú legyen.' ;;
    esac
fi

config_home=${XDG_CONFIG_HOME:-"$HOME/.config"}
data_home=${XDG_DATA_HOME:-"$HOME/.local/share"}
state_home=${XDG_STATE_HOME:-"$HOME/.local/state"}
noctalia_config_home=${NOCTALIA_CONFIG_HOME:-"$config_home"}
noctalia_data_home=${NOCTALIA_DATA_HOME:-"$data_home"}
noctalia_state_home=${NOCTALIA_STATE_HOME:-"$state_home"}
noctalia_settings=$noctalia_state_home/noctalia/settings.toml
backup_root=$state_home/arch-hypr-dotfiles
backup_dir=
for directory in "$config_home" "$data_home" "$state_home" \
    "$noctalia_config_home" "$noctalia_data_home" "$noctalia_state_home"; do
    [[ $directory == /* ]] || die "XDG paths must be absolute: $directory"
    [[ $directory != *[[:cntrl:]]* ]] || die "XDG paths must not contain control characters."
done

shopt -s globstar nullglob
sources=()
destinations=()
backup_paths=()

# Only files shipped in these two trees are managed by the installer.
for tree in config data; do
    for source in "$repo_dir/$tree"/**/*; do
        [[ -f $source ]] || continue
        if [[ -n $wallpaper_file && $source == */hypr/wallpaper.jpg ]]; then continue; fi
        relative_path=${source#"$repo_dir/$tree/"}
        relative_path=${relative_path%.in}
        case "$tree/$relative_path" in
            config/noctalia/*) target_root=$noctalia_config_home ;;
            data/noctalia/*) target_root=$noctalia_data_home ;;
            config/*) target_root=$config_home ;;
            data/*) target_root=$data_home ;;
        esac
        destination=$target_root/$relative_path
        if [[ -e $destination && ! -f $destination && ! -L $destination ]]; then
            die "Expected a file at $destination."
        fi
        if [[ -d $destination ]]; then
            die "Expected a file at $destination."
        fi
        sources+=("$source")
        destinations+=("$destination")
        backup_paths+=("$tree/$relative_path")
    done
done
(( ${#sources[@]} > 0 )) || die "The config and data files are missing from $repo_dir."


if [[ -n $wallpaper_file ]]; then
    sources+=("$wallpaper_file")
    destinations+=("$config_home/hypr/$wallpaper_name")
    backup_paths+=("config/hypr/$wallpaper_name")
fi

if $reset_noctalia && [[ -d $noctalia_settings ]]; then
    die "A Noctalia beállításfájl helyén könyvtár van: $noctalia_settings"
fi

packages=()
if ! $configs_only; then
    command -v pacman >/dev/null || die 'A csomagtelepítéshez meglévő Arch Linux kell.'
    [[ -r $repo_dir/packages.txt && -r $repo_dir/system/setup.sh ]] || die 'Hiányos telepítőcsomag.'
    mapfile -t packages < <(awk 'NF && $1 !~ /^#/ {print $1}' "$repo_dir/packages.txt")
    (( ${#packages[@]} )) || die 'Üres a packages.txt.'
    # shellcheck source=system/setup.sh
    source "$repo_dir/system/setup.sh"
fi

if $dry_run; then
    if ! $configs_only; then
        printf 'Asztali csomagok: %s\n' "${packages[*]}"
        printf '%s\n' 'AUR: yay. Luciole: hivatalos csomag, vagy luciole-git az AUR-ból.'
        printf '%s\n' 'Rendszerbeállítások: Bluetooth, szükség esetén NetworkManager, Noctalia Greeter.'
    fi
    printf 'Telepítendő: %s\n' "${destinations[@]}"
    if $reset_noctalia && [[ -e $noctalia_settings || -L $noctalia_settings ]]; then
        printf 'Mentésbe kerül: %s\n' "$noctalia_settings"
    fi
    printf 'Mentések: %s/backups\n' "$backup_root"
    exit 0
fi

umask 077
mkdir -p -- "$backup_root"
exec 9>"$backup_root/install.lock"
flock -n 9 || die 'Már fut egy telepítő ennek a felhasználónak.'
if ! $configs_only; then
    command -v sudo >/dev/null || die 'A csomagtelepítéshez sudo-jogos felhasználó kell.'
    sudo -v || die 'A felhasználó nem tudott sudo-jogosultságot szerezni.'
    install_packages
    for program in yay Hyprland hyprctl noctalia fuzzel gtk-launch kitty luciole wine firefox btop noctalia-greeter-session; do
        command -v "$program" >/dev/null || die "A csomagtelepítés után hiányzik: $program"
    done
fi

backup_file() {
    local source=$1 relative_path=$2 backup
    if [[ -z $backup_dir ]]; then
        mkdir -p -- "$backup_root/backups"
        backup_dir=$(mktemp -d -- "$backup_root/backups/$(date +%Y%m%d-%H%M%S).XXXXXXXX")
        printf 'Mentések: %s\n' "$backup_dir"
    fi
    backup=$backup_dir/$relative_path
    mkdir -p -- "${backup%/*}"
    cp -a -- "$source" "$backup"
}

# Quote absolute paths for use as TOML basic strings.
toml_path() {
    local value=$1
    value=${value//\\/\\\\}
    value=${value//\"/\\\"}
    printf '"%s"' "$value"
}

for index in "${!sources[@]}"; do
    source=${sources[index]}
    destination=${destinations[index]}
    mode=644
    if [[ $source == *.sh && $source != "$wallpaper_file" ]]; then
        mode=755
    fi

    [[ ! -d $destination ]] || die "A fájl helyén könyvtár van: $destination"
    mkdir -p -- "${destination%/*}"
    temp_file=$(mktemp -- "${destination%/*}/.dotfiles.XXXXXXXX")
    if [[ $source == */noctalia/config.toml.in ]]; then
        logo=$(toml_path "$noctalia_config_home/noctalia/archlinux-logo-white.png")
        wallpaper=$(toml_path "$config_home/hypr/wallpaper.jpg")
        if [[ -n $wallpaper_file ]]; then
            wallpaper=$(toml_path "$config_home/hypr/$wallpaper_name")
        fi
        while IFS= read -r line; do
            case $line in
                'custom_image = @ARCH_LOGO@') printf 'custom_image = %s\n' "$logo" ;;
                'path = @WALLPAPER@') printf 'path = %s\n' "$wallpaper" ;;
                '@LOCATION@')
                    if [[ -n $weather ]]; then printf 'address = %s\n' "$(toml_path "$weather")"; fi ;;
                *) printf '%s\n' "$line" ;;
            esac
        done < "$source" > "$temp_file"
    else
        cat -- "$source" > "$temp_file"
    fi

    if [[ -f $destination && ! -L $destination ]] &&
        [[ $(stat -c '%a' -- "$destination") == "$mode" ]] &&
        cmp -s -- "$temp_file" "$destination"; then
        rm -- "$temp_file"
        temp_file=
        continue
    fi

    if [[ -e $destination || -L $destination ]]; then
        backup_file "$destination" "${backup_paths[index]}"
    fi

    chmod "$mode" -- "$temp_file"
    mv -fT -- "$temp_file" "$destination"
    temp_file=
    printf 'Telepítve: %s\n' "$destination"
done

if [[ -e $noctalia_settings || -L $noctalia_settings ]]; then
    if $reset_noctalia; then
        backup_file "$noctalia_settings" state/noctalia/settings.toml
        rm -- "$noctalia_settings"
        printf '%s\n' 'A korábbi Noctalia GUI-beállítások a mentésbe kerültek.'
    else
        printf '%s\n' 'A Noctalia mentett GUI-beállításai elsőbbséget élveznek. Az alapértelmezett téma visszaállításához használható a --reset-noctalia-overrides kapcsoló.'
    fi
fi

if ! $configs_only; then
    work_dir=$(mktemp -d)
    work_dirs+=("$work_dir")
    if ! XDG_RUNTIME_DIR="$work_dir" Hyprland --verify-config \
        -c "$config_home/hypr/hyprland.lua" > "$work_dir/hyprland.log" 2>&1 ||
        ! grep -Fxq 'config ok' "$work_dir/hyprland.log"; then
        cat -- "$work_dir/hyprland.log" >&2
        die 'A Hyprland nem fogadta el a konfigurációt.'
    fi
    noctalia config validate "$noctalia_config_home/noctalia/config.toml" ||
        die 'A Noctalia nem fogadta el a konfigurációt.'

    configure_services

    if [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] && [[ $(hyprctl reload 2>/dev/null) == ok ]]; then
        if ! noctalia msg config-reload >/dev/null 2>&1; then
            hyprctl dispatch 'hl.dsp.exec_cmd("noctalia")' >/dev/null 2>&1 || true
        fi
    fi
fi

printf '\nA telepítés kész. A teljes munkamenethez indítsd újra a gépet, és válaszd a Hyprlandet.\n'
