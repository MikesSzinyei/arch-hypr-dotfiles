# Sourced by the installer. Only system operations use sudo.

install_packages() {
    local package
    local -a missing=()
    for package in "${packages[@]}"; do
        if ! pacman -Qq "$package" >/dev/null 2>&1; then missing+=("$package"); fi
    done
    if (( ${#missing[@]} )); then
        printf 'Telepítendő csomagok: %s\n' "${missing[*]}"
        sudo pacman -Syu --needed "${packages[@]}"
    else
        printf '%s\n' 'Az alapcsomagok már telepítve vannak.'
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
    printf 'AUR-csomag építése: %s (%s)\n' "$package" "$build_dir/$package/PKGBUILD"
    (cd "$build_dir/$package" && makepkg --syncdeps --install --needed)
}

backup_system_file() {
    local target=$1
    if sudo test -e "$target" || sudo test -L "$target"; then
        if [[ -z $system_backup ]]; then
            system_backup=$(sudo mktemp -d /var/backups/arch-hypr-dotfiles.XXXXXXXX)
            printf 'Rendszerfájlok mentése: %s\n' "$system_backup"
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

configure_services() {
    local network_unit network_configured=false manager candidate pam_file
    sudo systemctl enable --now bluetooth.service
    for network_unit in NetworkManager.service systemd-networkd.service dhcpcd.service connman.service iwd.service; do
        if systemctl is-enabled --quiet "$network_unit" || systemctl is-active --quiet "$network_unit"; then
            network_configured=true
            printf 'Hálózatkezelő: %s\n' "$network_unit"
            break
        fi
    done
    if ! $network_configured; then
        sudo systemctl enable --now NetworkManager.service
    fi

    # Determine the active default from the display-manager alias. Prepare the new greeter
    # before changing the boot target, and leave the current graphical session running.
    candidate=$(readlink /etc/systemd/system/display-manager.service || true)
    manager=${candidate##*/}
    if [[ -n $manager && $manager != greetd.service ]] && ! $switch_greeter; then
        printf 'A %s maradt az aktív bejelentkező. A Noctalia aktiválásához: ./install.sh --switch-greeter\n' "$manager"
        return
    fi

    sudo systemd-sysusers greetd.conf
    sudo systemd-tmpfiles --create noctalia-greeter.conf
    sudo env GREETER_USER=greeter noctalia-greeter-apply-appearance --setup-system
    install_system_file "$repo_dir/system/greetd.toml" /etc/greetd/config.toml
    install_system_file "$repo_dir/system/greeter.toml" /var/lib/noctalia-greeter/greeter.toml
    install_system_file "$repo_dir/config/hypr/wallpaper.jpg" /usr/local/share/arch-hypr-dotfiles/wallpaper.jpg

    pam_file=$(mktemp -p "$work_dir")
    sudo cat /etc/pam.d/greetd > "$pam_file"
    if ! grep -Eq '^auth[[:space:]].*pam_gnome_keyring[.]so' "$pam_file"; then
        printf '\nauth optional pam_gnome_keyring.so\n' >> "$pam_file"
    fi
    if ! grep -Eq '^session[[:space:]].*pam_gnome_keyring[.]so' "$pam_file"; then
        printf '\nsession optional pam_gnome_keyring.so auto_start\n' >> "$pam_file"
    fi
    install_system_file "$pam_file" /etc/pam.d/greetd

    if [[ -n $manager && $manager != greetd.service ]]; then
        sudo systemctl disable "$manager"
        if ! sudo systemctl enable greetd.service; then
            sudo systemctl enable "$manager"
            return 1
        fi
    else
        sudo systemctl enable greetd.service
    fi
    sudo systemctl set-default graphical.target
    printf '%s\n' 'A Noctalia Greeter a következő újraindításkor indul.'
}
