#!/bin/sh
set -eu

# Placeholder test signing key (Ed25519 PEM). Replace with the production release key before shipping.
FRIDAY_PUBKEY_PEM='-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEAEEwGmuFo31Ro24+PVyCQzIMEgfp85j+GkVNGRPLDgQk=
-----END PUBLIC KEY-----'

FRIDAY_DEFAULT_BASE_URL='https://friday.vastveit.dev/releases/linux'

TMP_DIR=""
USE_ANSI=0
EYE_DRAWN=0
CURSOR_HIDDEN=0

cleanup() {
    if [ "$CURSOR_HIDDEN" -eq 1 ]; then
        printf '\033[?25h\033[0m'
        CURSOR_HIDDEN=0
    fi
    if [ -n "$TMP_DIR" ] && [ -d "$TMP_DIR" ]; then
        rm -rf -- "$TMP_DIR"
    fi
}

die() {
    if [ "$EYE_DRAWN" -eq 1 ]; then
        printf '\n'
        EYE_DRAWN=0
    fi
    printf 'friday-install: %s\n' "$1" >&2
    exit 1
}

init_tty() {
    if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != "dumb" ]; then
        USE_ANSI=1
    else
        USE_ANSI=0
    fi
}

draw_eyes() {
    frame="$1"
    status_line="$2"

    if [ "$USE_ANSI" -eq 0 ]; then
        printf '%s\n' "$status_line"
        return 0
    fi

    if [ "$CURSOR_HIDDEN" -eq 0 ]; then
        printf '\033[?25l'
        CURSOR_HIDDEN=1
    fi
    if [ "$EYE_DRAWN" -eq 1 ]; then
        printf '\033[7A\r'
    fi

    case "$frame" in
        open)
            r1='   ▄██▄    ▄██▄   '
            r2='   ████    ████   '
            r3='   █▀▀█    █▀▀█   '
            ;;
        right)
            r1='    ▄██▄    ▄██▄  '
            r2='    ████    ████  '
            r3='    █▀▀█    █▀▀█  '
            ;;
        half)
            r1='                  '
            r2='   ▄▄▄▄    ▄▄▄▄   '
            r3='   ▀██▀    ▀██▀   '
            ;;
        blink)
            r1='                  '
            r2='   ▀▄▄▀    ▀▄▄▀   '
            r3='                  '
            ;;
        happy)
            r1='                  '
            r2='   ▄▀▀▄    ▄▀▀▄   '
            r3='                  '
            ;;
        *)
            r1='   ▄██▄    ▄██▄   '
            r2='   ████    ████   '
            r3='   █▀▀█    █▀▀█   '
            ;;
    esac

    printf '  \033[90m╭──────────────────╮\033[0m\033[K\n'
    printf '  \033[90m│\033[40;97m%s\033[0;90m│\033[0m\033[K\n' "$r1"
    printf '  \033[90m│\033[40;97m%s\033[0;90m│\033[0m\033[K\n' "$r2"
    printf '  \033[90m│\033[40;97m%s\033[0;90m│\033[0m\033[K\n' "$r3"
    printf '  \033[90m╰──────────────────╯\033[0m\033[K\n'
    printf '\033[K\n'
    printf '  %s\033[K\n' "$status_line"
    EYE_DRAWN=1
}

detect_arch() {
    raw_arch=$(uname -m)
    case "$raw_arch" in
        x86_64|amd64) printf 'x86_64\n' ;;
        aarch64|arm64) printf 'aarch64\n' ;;
        *) die "unsupported CPU architecture: $raw_arch (Friday supports x86_64 and aarch64)" ;;
    esac
}

detect_distro() {
    if [ -n "${FRIDAY_TEST_DISTRO:-}" ]; then
        printf '%s\n' "$FRIDAY_TEST_DISTRO"
        return 0
    fi
    if [ ! -r /etc/os-release ]; then
        printf 'unknown\n'
        return 0
    fi
    os_id=""
    os_like=""
    os_ver=""
    while IFS='=' read -r k v; do
        v=$(printf '%s' "$v" | tr -d '"')
        case "$k" in
            ID) os_id="$v" ;;
            ID_LIKE) os_like="$v" ;;
            VERSION_ID) os_ver="$v" ;;
        esac
    done < /etc/os-release

    case "$os_id" in
        arch|manjaro|endeavouros|cachyos|garuda) printf 'arch\n' ;;
        debian)
            case "$os_ver" in
                11|12|11.*|12.*) printf 'debian-legacy\n' ;;
                *) printf 'debian\n' ;;
            esac
            ;;
        ubuntu|pop|linuxmint|elementary)
            case "$os_ver" in
                20.*|22.*) printf 'debian-legacy\n' ;;
                *) printf 'ubuntu\n' ;;
            esac
            ;;
        fedora|nobara|bazzite) printf 'fedora\n' ;;
        opensuse*|suse|sled|sles) printf 'opensuse\n' ;;
        *)
            case " $os_like " in
                *" arch "*) printf 'arch\n' ;;
                *" debian "*|*" ubuntu "*) printf 'debian\n' ;;
                *" fedora "*) printf 'fedora\n' ;;
                *" suse "*|*" opensuse "*) printf 'opensuse\n' ;;
                *) printf 'unknown\n' ;;
            esac
            ;;
    esac
}

detect_desktop() {
    desk="${XDG_CURRENT_DESKTOP:-${DESKTOP_SESSION:-}}"
    if [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
        printf 'hyprland\n'
        return 0
    fi
    case "$desk" in
        *Hyprland*|*hyprland*) printf 'hyprland\n' ;;
        *KDE*|*kde*|*Plasma*|*plasma*) printf 'kde\n' ;;
        *)
            if [ -n "${KDE_FULL_SESSION:-}" ]; then
                printf 'kde\n'
            else
                printf '%s\n' "${desk:-unknown}"
            fi
            ;;
    esac
}

detect_gpu() {
    if [ -d /sys/module/nvidia ] || [ -r /proc/driver/nvidia/version ]; then
        printf 'nvidia\n'
        return 0
    fi
    if command -v lspci >/dev/null 2>&1; then
        gpu_line=$(lspci 2>/dev/null | grep -iE 'vga|3d|display' | head -n 1 || true)
        case "$gpu_line" in
            *NVIDIA*|*nvidia*) printf 'nvidia\n'; return 0 ;;
            *AMD*|*ATI*|*Radeon*) printf 'amd\n'; return 0 ;;
            *Intel*) printf 'intel\n'; return 0 ;;
        esac
    fi
    printf 'unknown\n'
}

has_shared_lib() {
    soname="$1"
    # Verify the resolved path is a readable non-empty regular file, not just a stale ld.so.cache entry.
    if command -v ldconfig >/dev/null 2>&1; then
        found_paths=$(ldconfig -p 2>/dev/null | awk -v lib="$soname" '$1 == lib { print $NF }')
        for p in $found_paths; do
            if [ -f "$p" ] && [ -r "$p" ] && [ -s "$p" ]; then
                return 0
            fi
        done
    fi
    for dir in /usr/lib /usr/lib64 /lib /lib64 /usr/lib/x86_64-linux-gnu /usr/lib/aarch64-linux-gnu /usr/local/lib; do
        if [ -f "$dir/$soname" ] && [ -r "$dir/$soname" ] && [ -s "$dir/$soname" ]; then
            return 0
        fi
    done
    return 1
}

pkg_name_for() {
    distro="$1"
    dep="$2"
    case "$distro:$dep" in
        arch:webkit) printf 'webkit2gtk-4.1' ;;
        arch:gtk3) printf 'gtk3' ;;
        arch:layer) printf 'gtk-layer-shell' ;;
        arch:tray) printf 'libayatana-appindicator' ;;
        arch:openssl) printf 'openssl' ;;
        arch:curl) printf 'curl' ;;

        debian:webkit|ubuntu:webkit|debian-legacy:webkit) printf 'libwebkit2gtk-4.1-0' ;;
        debian:gtk3|ubuntu:gtk3) printf 'libgtk-3-0t64' ;;
        debian-legacy:gtk3) printf 'libgtk-3-0' ;;
        debian:layer|ubuntu:layer|debian-legacy:layer) printf 'libgtk-layer-shell0' ;;
        debian:tray|ubuntu:tray|debian-legacy:tray) printf 'libayatana-appindicator3-1' ;;
        debian:openssl|ubuntu:openssl|debian-legacy:openssl) printf 'openssl' ;;
        debian:curl|ubuntu:curl|debian-legacy:curl) printf 'curl' ;;

        fedora:webkit) printf 'webkit2gtk4.1' ;;
        fedora:gtk3) printf 'gtk3' ;;
        fedora:layer) printf 'gtk-layer-shell' ;;
        fedora:tray) printf 'libayatana-appindicator-gtk3' ;;
        fedora:openssl) printf 'openssl' ;;
        fedora:curl) printf 'curl' ;;

        opensuse:webkit) printf 'libwebkit2gtk-4_1-0' ;;
        opensuse:gtk3) printf 'libgtk-3-0' ;;
        opensuse:layer) printf 'libgtk-layer-shell0' ;;
        opensuse:tray) printf 'libayatana-appindicator3-1' ;;
        opensuse:openssl) printf 'openssl' ;;
        opensuse:curl) printf 'curl' ;;
        *) printf '%s' "$dep" ;;
    esac
}

install_cmd_for() {
    distro="$1"
    shift
    pkgs=""
    for dep in "$@"; do
        pkg=$(pkg_name_for "$distro" "$dep")
        pkgs="${pkgs:+$pkgs }$pkg"
    done
    case "$distro" in
        arch) printf 'sudo pacman -S --needed %s\n' "$pkgs" ;;
        debian|ubuntu|debian-legacy) printf 'sudo apt install %s\n' "$pkgs" ;;
        fedora) printf 'sudo dnf install %s\n' "$pkgs" ;;
        opensuse) printf 'sudo zypper install %s\n' "$pkgs" ;;
        *) printf 'Install missing packages for your distribution: %s\n' "$pkgs" ;;
    esac
}

check_system_deps() {
    distro="$1"
    missing=""

    has_shared_lib "libwebkit2gtk-4.1.so.0" || missing="${missing:+$missing }webkit"
    has_shared_lib "libgtk-3.so.0" || missing="${missing:+$missing }gtk3"
    has_shared_lib "libgtk-layer-shell.so.0" || missing="${missing:+$missing }layer"
    has_shared_lib "libayatana-appindicator3.so.1" || has_shared_lib "libappindicator3.so.1" \
        || missing="${missing:+$missing }tray"
    command -v openssl >/dev/null 2>&1 || missing="${missing:+$missing }openssl"
    command -v curl >/dev/null 2>&1 || missing="${missing:+$missing }curl"
    command -v tar >/dev/null 2>&1 || die "tar is required to unpack Friday"

    if [ -n "$missing" ]; then
        printf 'Missing required system packages for %s.\n' "$distro" >&2
        printf 'Install them first, then re-run this installer:\n\n' >&2
        # shellcheck disable=SC2086
        printf '  %s\n' "$(install_cmd_for "$distro" $missing)" >&2
        exit 1
    fi
}

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{ print $1 }'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{ print $1 }'
    else
        die "neither sha256sum nor shasum is available to verify checksums"
    fi
}

download_with_eyes() {
    url="$1"
    dest="$2"
    label="$3"

    if [ "$USE_ANSI" -eq 0 ]; then
        printf 'Downloading %s...\n' "$label"
        curl -fsSL -o "$dest" "$url" || die "failed to download $url"
        return 0
    fi

    curl_err="$TMP_DIR/curl.err"
    curl -fsSL -o "$dest" "$url" 2>"$curl_err" &
    dl_pid=$!

    tick=0
    while kill -0 "$dl_pid" 2>/dev/null; do
        bytes=0
        if [ -f "$dest" ]; then
            bytes=$(wc -c < "$dest" | tr -d ' ')
        fi
        kb=$((bytes / 1024))
        case $((tick % 12)) in
            0|1|2) frame="open" ;;
            3|4) frame="right" ;;
            5|6|7|8) frame="open" ;;
            9) frame="half" ;;
            10) frame="blink" ;;
            11) frame="half" ;;
        esac
        draw_eyes "$frame" "Downloading $label... (${kb} KiB)"
        tick=$((tick + 1))
        sleep 0.15
    done

    if ! wait "$dl_pid"; then
        err_msg=$(cat "$curl_err" 2>/dev/null || true)
        die "failed to download $url${err_msg:+: $err_msg}"
    fi
    bytes=$(wc -c < "$dest" | tr -d ' ')
    kb=$((bytes / 1024))
    draw_eyes "open" "Downloaded $label (${kb} KiB)"
}

verify_download() {
    tarball="$1"
    sha_file="$2"
    sig_file="$3"

    draw_eyes "open" "Verifying SHA-256 and Ed25519 signature..."

    expected=$(awk '{ print $1; exit }' "$sha_file")
    [ -n "$expected" ] || die "checksum file is empty or invalid"
    actual=$(sha256_of "$tarball")
    if [ "$actual" != "$expected" ]; then
        die "SHA-256 mismatch (expected $expected, got $actual); refusing to unpack"
    fi

    # Fail closed if openssl is absent or the signature does not match the embedded public key.
    command -v openssl >/dev/null 2>&1 || die "openssl is required to verify the release signature"
    pub_file="$TMP_DIR/friday-release.pub"
    printf '%s\n' "$FRIDAY_PUBKEY_PEM" > "$pub_file"
    if ! openssl pkeyutl -verify -pubin -inkey "$pub_file" -rawin -sigfile "$sig_file" -in "$tarball" >/dev/null 2>&1; then
        die "Ed25519 signature verification failed; refusing to unpack"
    fi
}

write_user_desktop_entry() {
    dest="$1"
    bin_path="$2"
    autostart="$3"

    mkdir -p "$(dirname "$dest")"
    tmp_entry="$TMP_DIR/$(basename "$dest").$$"
    {
        printf '[Desktop Entry]\n'
        printf 'Type=Application\n'
        printf 'Name=Friday\n'
        printf 'Comment=Voice and screen companion\n'
        printf 'Icon=friday\n'
        printf 'Terminal=false\n'
        printf 'Categories=Utility;\n'
        printf 'StartupNotify=false\n'
        if [ "$autostart" -eq 1 ]; then
            printf 'Exec=%s\n' "$bin_path"
            printf 'X-GNOME-Autostart-enabled=true\n'
        else
            # KWin grants silent ScreenShot2 and fake_input only when the program in Exec matches /proc/<pid>/exe.
            printf 'Exec=%s %%u\n' "$bin_path"
            printf 'MimeType=x-scheme-handler/friday;\n'
            printf 'X-KDE-DBUS-Restricted-Interfaces=org.kde.KWin.ScreenShot2\n'
            printf 'X-KDE-Wayland-Interfaces=org_kde_kwin_fake_input\n'
        fi
    } > "$tmp_entry"
    chmod 0644 "$tmp_entry"
    mv -f "$tmp_entry" "$dest"
}

refresh_desktop_caches() {
    data_home="$1"
    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database "$data_home/applications" >/dev/null 2>&1 || true
    fi
    if command -v gtk-update-icon-cache >/dev/null 2>&1; then
        gtk-update-icon-cache -f -t "$data_home/icons/hicolor" >/dev/null 2>&1 || true
    fi
    if command -v kbuildsycoca6 >/dev/null 2>&1; then
        kbuildsycoca6 --noincremental >/dev/null 2>&1 || true
    fi
}

install_from_tarball() {
    tarball="$1"
    stem="$2"

    bin_dir="${HOME}/.local/bin"
    data_home="${XDG_DATA_HOME:-${HOME}/.local/share}"
    config_home="${XDG_CONFIG_HOME:-${HOME}/.config}"
    state_home="${XDG_STATE_HOME:-${HOME}/.local/state}"
    manifest_file="$state_home/friday/install-manifest.txt"

    extract_dir="$TMP_DIR/extract"
    mkdir -p "$extract_dir"
    tar -C "$extract_dir" -xzf "$tarball"

    src_root="$extract_dir/$stem"
    [ -x "$src_root/bin/friday" ] || die "archive missing bin/friday"

    mkdir -p "$bin_dir" "$data_home/applications" "$config_home/autostart" "$state_home/friday"
    canonical_bin_dir=$(CDPATH='' cd -- "$bin_dir" && pwd)
    bin_path="$canonical_bin_dir/friday"

    new_manifest="$TMP_DIR/new-manifest.txt"
    : > "$new_manifest"

    cp "$src_root/bin/friday" "$bin_dir/friday.new"
    chmod 0755 "$bin_dir/friday.new"
    mv -f "$bin_dir/friday.new" "$bin_path"
    printf '%s\n' "$bin_path" >> "$new_manifest"

    for size in 32x32 128x128 256x256 512x512; do
        src_icon="$src_root/share/icons/hicolor/$size/apps/friday.png"
        if [ -f "$src_icon" ]; then
            dst_icon_dir="$data_home/icons/hicolor/$size/apps"
            mkdir -p "$dst_icon_dir"
            cp "$src_icon" "$dst_icon_dir/friday.png.new"
            chmod 0644 "$dst_icon_dir/friday.png.new"
            mv -f "$dst_icon_dir/friday.png.new" "$dst_icon_dir/friday.png"
            printf '%s\n' "$dst_icon_dir/friday.png" >> "$new_manifest"
        fi
    done

    app_desktop="$data_home/applications/friday.desktop"
    autostart_desktop="$config_home/autostart/friday.desktop"
    write_user_desktop_entry "$app_desktop" "$bin_path" 0
    write_user_desktop_entry "$autostart_desktop" "$bin_path" 1
    printf '%s\n' "$app_desktop" >> "$new_manifest"
    printf '%s\n' "$autostart_desktop" >> "$new_manifest"

    if [ -f "$manifest_file" ]; then
        cp "$manifest_file" "$TMP_DIR/old-manifest.txt"
        while IFS= read -r old_path; do
            [ -n "$old_path" ] || continue
            if ! grep -Fxq -- "$old_path" "$new_manifest" && [ "$old_path" != "$manifest_file" ]; then
                rm -f -- "$old_path"
            fi
        done < "$TMP_DIR/old-manifest.txt"
    fi

    printf '%s\n' "$manifest_file" >> "$new_manifest"
    mv -f "$new_manifest" "$manifest_file"
    chmod 0644 "$manifest_file"

    refresh_desktop_caches "$data_home"
    printf '%s\n' "$bin_path"
}

uninstall_friday() {
    purge="$1"
    data_home="${XDG_DATA_HOME:-${HOME}/.local/share}"
    state_home="${XDG_STATE_HOME:-${HOME}/.local/state}"
    manifest_file="$state_home/friday/install-manifest.txt"

    if [ ! -f "$manifest_file" ]; then
        die "no install manifest found at $manifest_file"
    fi

    while IFS= read -r path; do
        [ -n "$path" ] || continue
        if [ -e "$path" ] || [ -L "$path" ]; then
            rm -f -- "$path"
        fi
    done < "$manifest_file"
    rm -f -- "$manifest_file"
    rmdir "$state_home/friday" 2>/dev/null || true

    if [ "$purge" -eq 1 ]; then
        friday_data="${FRIDAY_HOME:-$data_home/Friday}"
        rm -rf -- "$friday_data"
        printf 'Removed Friday and purged user data.\n'
    else
        printf 'Removed Friday. Your data folder was kept.\n'
    fi

    refresh_desktop_caches "$data_home"
}

usage() {
    cat <<'EOF'
Usage: install.sh [OPTIONS]
  --version VER               Install a specific version instead of latest
  --allow-untested-desktop    Continue on desktops other than Hyprland or KDE Plasma
  --no-launch                 Do not start Friday after installing
  --uninstall                 Remove installed files listed in the manifest
  --purge                     With --uninstall, also remove Friday's data folder
  --print-deps-cmd DISTRO     Print the dependency install command for DISTRO and exit
  -h, --help                  Show this help
EOF
}

main() {
    trap cleanup EXIT INT TERM
    init_tty

    version="${FRIDAY_VERSION:-}"
    base_url="${FRIDAY_BASE_URL:-$FRIDAY_DEFAULT_BASE_URL}"
    allow_untested=0
    no_launch=0
    do_uninstall=0
    do_purge=0
    print_deps_distro=""

    while [ "$#" -gt 0 ]; do
        case "$1" in
            --version) version="${2:-}"; shift 2 ;;
            --allow-untested-desktop) allow_untested=1; shift ;;
            --no-launch) no_launch=1; shift ;;
            --uninstall) do_uninstall=1; shift ;;
            --purge) do_purge=1; shift ;;
            --print-deps-cmd) print_deps_distro="${2:-}"; shift 2 ;;
            -h|--help) usage; exit 0 ;;
            *) die "unknown option: $1" ;;
        esac
    done

    if [ -n "$print_deps_distro" ]; then
        install_cmd_for "$print_deps_distro" webkit gtk3 layer tray openssl curl
        exit 0
    fi

    if [ "$do_uninstall" -eq 1 ]; then
        uninstall_friday "$do_purge"
        exit 0
    fi

    if [ "$(id -u)" -eq 0 ]; then
        die "do not run as root; Friday installs per user under ~/.local"
    fi

    arch=$(detect_arch)
    distro=$(detect_distro)
    desktop=$(detect_desktop)
    gpu=$(detect_gpu)

    case "$desktop" in
        hyprland|kde) ;;
        *)
            if [ "$allow_untested" -ne 1 ]; then
                die "detected desktop '$desktop' is untested (Friday is tested on Hyprland and KDE Plasma on Wayland); re-run with --allow-untested-desktop to continue"
            fi
            printf 'Warning: continuing on untested desktop (%s).\n' "$desktop" >&2
            ;;
    esac

    if [ "${XDG_SESSION_TYPE:-wayland}" = "x11" ] && [ "$allow_untested" -ne 1 ]; then
        die "X11 session detected (Friday requires Wayland on Hyprland or KDE Plasma); re-run with --allow-untested-desktop to continue"
    fi

    check_system_deps "$distro"

    TMP_DIR=$(mktemp -d)
    chmod 0700 "$TMP_DIR"

    draw_eyes "open" "Detected $distro ($arch, $desktop, gpu: $gpu)"

    if [ -z "$version" ]; then
        latest_file="$TMP_DIR/latest.txt"
        curl -fsSL -o "$latest_file" "${base_url%/}/latest.txt" || die "failed to fetch ${base_url%/}/latest.txt"
        version=$(tr -d ' \t\r\n' < "$latest_file")
        [ -n "$version" ] || die "latest.txt was empty"
    fi

    # The version becomes part of a file path before anything is verified.
    case "$version" in
        *[!0-9A-Za-z.+-]* | .*) die "refusing a version with unexpected characters" ;;
    esac

    stem="friday-${version}-linux-${arch}"
    tarball_name="${stem}.tar.gz"
    tarball="$TMP_DIR/$tarball_name"
    sha_file="$TMP_DIR/${tarball_name}.sha256"
    sig_file="$TMP_DIR/${tarball_name}.sig"

    download_with_eyes "${base_url%/}/${tarball_name}" "$tarball" "Friday $version"
    curl -fsSL -o "$sha_file" "${base_url%/}/${tarball_name}.sha256" || die "failed to download checksum file"
    curl -fsSL -o "$sig_file" "${base_url%/}/${tarball_name}.sig" || die "failed to download signature file"

    verify_download "$tarball" "$sha_file" "$sig_file"

    draw_eyes "open" "Installing Friday $version under ~/.local..."
    bin_path=$(install_from_tarball "$tarball" "$stem")

    draw_eyes "happy" "Friday $version installed ($distro / $desktop / gpu: $gpu)"

    if [ "$CURSOR_HIDDEN" -eq 1 ]; then
        printf '\033[?25h\033[0m'
        CURSOR_HIDDEN=0
    fi

    case ":${PATH:-}:" in
        *":$(dirname "$bin_path"):"*) ;;
        *) printf 'Note: add %s to your PATH to run friday from the terminal.\n' "$(dirname "$bin_path")" ;;
    esac

    if [ "$gpu" = "nvidia" ]; then
        printf 'Note: NVIDIA GPU detected; Friday applies its Wayland explicit-sync workaround automatically.\n'
    fi

    if [ "$no_launch" -eq 0 ]; then
        nohup "$bin_path" >/dev/null 2>&1 &
    fi
}

main "$@"
