# Sourced by the installer. Only system operations use sudo.

install_packages() {
    local package
    local -a missing=()
    for package in "${packages[@]}"; do
        if ! pacman -Qq "$package" >/dev/null 2>&1; then missing+=("$package"); fi
    done
    if (( ${#missing[@]} )); then
        printf 'Packages to install: %s\n' "${missing[*]}"
        sudo pacman -Syu --needed "${packages[@]}"
    else
        printf '%s\n' 'The base desktop packages are already installed.'
    fi

    if ! command -v yay >/dev/null; then
        install_aur yay
    fi
    if ! command -v luciole >/dev/null; then
        if pacman -Si luciole >/dev/null 2>&1; then
            sudo pacman -S --needed luciole
        else
            install_aur luciole-git
        fi
    fi
}

install_aur() {
    local package=$1 build_dir
    if ! pacman -Qq base-devel >/dev/null 2>&1; then
        sudo pacman -S --needed base-devel
    fi
    build_dir=$(mktemp -d)
    work_dirs+=("$build_dir")
    git clone -- "https://aur.archlinux.org/$package.git" "$build_dir/$package"
    printf 'Building AUR package: %s (%s)\n' "$package" "$build_dir/$package/PKGBUILD"
    (cd "$build_dir/$package" && makepkg --syncdeps --install --needed)
}

backup_system_file() {
    local target=$1
    if sudo test -e "$target" || sudo test -L "$target"; then
        if [[ -z $system_backup ]]; then
            sudo mkdir -p -- /var/backups
            system_backup=$(sudo mktemp -d /var/backups/arch-hypr-dotfiles.XXXXXXXX)
            printf 'System file backups: %s\n' "$system_backup"
        fi
        sudo mkdir -p -- "$system_backup${target%/*}"
        sudo cp -a -- "$target" "$system_backup$target"
    fi
}

install_system_file() {
    local source=$1 target=$2 mode=${3:-644}
    if sudo test -f "$target" && sudo cmp -s -- "$source" "$target"; then return; fi
    backup_system_file "$target"
    sudo install -Dm "$mode" -- "$source" "$target"
}

configure_greeter_appearance() {
    local config_file wallpaper_source wallpaper_target
    config_file=$(mktemp -p "$work_dir")
    wallpaper_source=$repo_dir/config/hypr/wallpaper.jpg
    wallpaper_target=/usr/local/share/arch-hypr-dotfiles/wallpaper.jpg
    if [[ -n $wallpaper_file ]]; then
        wallpaper_source=$wallpaper_file
        wallpaper_target=/usr/local/share/arch-hypr-dotfiles/$wallpaper_name
    fi

    sed "s@^path = .*@path = \"$wallpaper_target\"@" "$repo_dir/system/greeter.toml" > "$config_file"
    printf '\n[appearance.palette]\n' >> "$config_file"
    # The greeter uses the older role names for the surface and outline variants.
    jq -er '
        .dark | {
            primary, on_primary, secondary, on_secondary, tertiary, on_tertiary,
            error, on_error, surface, on_surface, on_surface_variant, shadow, hover, on_hover,
            surface_variant: .surface_container, outline: .outline_variant
        } | to_entries[]
        | if (.value | if type == "string" then test("^#[0-9a-fA-F]{6}$") else false end)
          then "\(.key) = \(.value | @json)"
          else error("Invalid greeter palette color: \(.key)")
          end
    ' "$repo_dir/config/noctalia/palettes/Hyprland.json" >> "$config_file" ||
        die 'Could not generate the Noctalia Greeter palette.'

    install_system_file "$wallpaper_source" "$wallpaper_target"
    install_system_file "$config_file" /var/lib/noctalia-greeter/greeter.toml
}

configure_services() {
    local network_unit network_configured=false pam_file
    sudo systemctl enable --now bluetooth.service
    for network_unit in NetworkManager.service systemd-networkd.service dhcpcd.service connman.service iwd.service; do
        if systemctl is-enabled --quiet "$network_unit" || systemctl is-active --quiet "$network_unit"; then
            network_configured=true
            printf 'Network manager: %s\n' "$network_unit"
            break
        fi
    done
    if ! $network_configured; then
        sudo systemctl enable --now NetworkManager.service
    fi

    sudo systemd-sysusers greetd.conf
    sudo systemd-tmpfiles --create noctalia-greeter.conf
    sudo env GREETER_USER=greeter noctalia-greeter-apply-appearance --setup-system
    install_system_file "$repo_dir/system/greetd.toml" /etc/greetd/config.toml
    configure_greeter_appearance

    pam_file=$(mktemp -p "$work_dir")
    sudo cat /etc/pam.d/greetd > "$pam_file"
    if ! grep -Eq '^auth[[:space:]].*pam_gnome_keyring[.]so' "$pam_file"; then
        printf '\nauth optional pam_gnome_keyring.so\n' >> "$pam_file"
    fi
    if ! grep -Eq '^session[[:space:]].*pam_gnome_keyring[.]so' "$pam_file"; then
        printf '\nsession optional pam_gnome_keyring.so auto_start\n' >> "$pam_file"
    fi
    install_system_file "$pam_file" /etc/pam.d/greetd

    switch_to_greetd
}

# Query the display-manager alias and managers that can be enabled independently,
# such as Ly instances attached to a virtual terminal.
switch_to_greetd() {
    local manager unit state autovt
    local -A previous=()
    local -a disabled=() scope=()
    manager=$(systemctl show --property=Id --value display-manager.service 2>/dev/null || true)
    if [[ -z $manager || $manager == display-manager.service ]]; then
        manager=$(readlink /etc/systemd/system/display-manager.service || true)
        manager=${manager##*/}
    fi
    if [[ $manager == *.service && $manager != greetd.service && $manager != display-manager.service ]]; then
        previous[$manager]=enabled
    fi
    # Archinstall specifically enables this instance, even on systems where
    # list-unit-files reports only the template.
    if state=$(systemctl is-enabled ly@tty1.service 2>/dev/null); then
        previous[ly@tty1.service]=$state
    fi
    autovt=$(readlink /etc/systemd/system/autovt@.service || true)
    while read -r unit state _; do
        if [[ $unit == *.service ]]; then previous[$unit]=$state; fi
    done < <(systemctl list-unit-files --state=enabled,enabled-runtime --no-legend --no-pager \
        sddm.service gdm.service lightdm.service lxdm.service xdm.service emptty.service \
        cosmic-greeter.service plasmalogin.service ly.service 'ly@*.service' 'ly-kmsconvt@*.service' 2>/dev/null)

    sudo systemctl unmask greetd.service
    for unit in "${!previous[@]}"; do
        state=${previous[$unit]}
        scope=()
        if [[ $state == enabled-runtime ]]; then scope=(--runtime); fi
        if sudo systemctl "${scope[@]}" disable -- "$unit"; then
            disabled+=("$unit")
        else
            restore_display_managers "${disabled[@]}"
            die "Could not disable the previous display manager: $unit"
        fi
    done

    if ! sudo systemctl enable --force greetd.service ||
        ! sudo systemctl is-enabled --quiet greetd.service ||
        ! sudo systemctl set-default graphical.target; then
        if (( ${#disabled[@]} )); then
            sudo systemctl disable greetd.service || true
            restore_display_managers "${disabled[@]}"
        fi
        die 'Could not set Noctalia Greeter as the default login screen.'
    fi
    # Ly can also take over logind's on-demand virtual terminal login.
    # Point this alias back to the stock console login without enabling getty on VT1.
    case ${autovt##*/} in
        ly@.service|ly-kmsconvt@.service)
            sudo ln -sfn -- /usr/lib/systemd/system/getty@.service /etc/systemd/system/autovt@.service
            sudo systemctl daemon-reload
            ;;
    esac
    printf '%s\n' 'Noctalia Greeter is set to start on the next boot.'
}

restore_display_managers() {
    local unit
    local -a scope=()
    for unit in "$@"; do
        scope=()
        if [[ ${previous[$unit]} == enabled-runtime ]]; then scope=(--runtime); fi
        if ! sudo systemctl "${scope[@]}" enable --force -- "$unit"; then
            printf 'Could not restore the previous display manager: %s\n' "$unit" >&2
        fi
    done
}

# These stock profile apps have direct replacements in the installed desktop.
replaced_apps=(dolphin wofi dunst polkit-kde-agent hyprpolkitagent)

remove_replaced_apps() {
    local package
    for package in "${replaced_apps[@]}"; do
        pacman -Qq "$package" >/dev/null 2>&1 || continue
        printf 'Removing replaced desktop package: %s\n' "$package"
        if ! sudo pacman -R -- "$package"; then
            printf 'Package kept: %s. See the Pacman output above.\n' "$package" >&2
        fi
    done
}
