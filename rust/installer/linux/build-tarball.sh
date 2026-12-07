#!/bin/sh
set -eu

usage() {
    cat <<'EOF' >&2
Usage: build-tarball.sh --binary PATH --version VER --out DIR --key PRIVKEY.pem [--icons DIR] [--arch ARCH]
EOF
    exit 2
}

normalize_arch() {
    case "$1" in
        x86_64|amd64) printf 'x86_64\n' ;;
        aarch64|arm64) printf 'aarch64\n' ;;
        *)
            printf 'error: unsupported architecture: %s\n' "$1" >&2
            exit 1
            ;;
    esac
}

sha256_file() {
    file_dir=$(dirname "$1")
    file_name=$(basename "$1")
    if command -v sha256sum >/dev/null 2>&1; then
        (cd "$file_dir" && sha256sum "$file_name")
    elif command -v shasum >/dev/null 2>&1; then
        (cd "$file_dir" && shasum -a 256 "$file_name")
    else
        printf 'error: neither sha256sum nor shasum is available\n' >&2
        exit 1
    fi
}

write_desktop_entry() {
    cat <<'EOF' > "$1"
[Desktop Entry]
Type=Application
Name=Friday
Comment=Voice and screen companion
Exec=/usr/bin/friday %u
MimeType=x-scheme-handler/friday;
Icon=friday
Terminal=false
Categories=Utility;
StartupNotify=false
X-KDE-DBUS-Restricted-Interfaces=org.kde.KWin.ScreenShot2
X-KDE-Wayland-Interfaces=org_kde_kwin_fake_input
EOF
    chmod 0644 "$1"
}

main() {
    binary=""
    version=""
    out_dir=""
    key_file=""
    icons_dir=""
    arch=$(uname -m)

    while [ "$#" -gt 0 ]; do
        case "$1" in
            --binary) binary="${2:-}"; shift 2 ;;
            --version) version="${2:-}"; shift 2 ;;
            --out) out_dir="${2:-}"; shift 2 ;;
            --key) key_file="${2:-}"; shift 2 ;;
            --icons) icons_dir="${2:-}"; shift 2 ;;
            --arch) arch="${2:-}"; shift 2 ;;
            -h|--help) usage ;;
            *) printf 'error: unknown option: %s\n' "$1" >&2; usage ;;
        esac
    done

    [ -n "$binary" ] && [ -n "$version" ] && [ -n "$out_dir" ] && [ -n "$key_file" ] || usage
    [ -x "$binary" ] || { printf 'error: binary not executable: %s\n' "$binary" >&2; exit 1; }
    [ -r "$key_file" ] || { printf 'error: signing key not readable: %s\n' "$key_file" >&2; exit 1; }

    if [ -z "$icons_dir" ]; then
        script_dir=$(CDPATH='' cd -- "$(dirname "$0")" && pwd)
        icons_dir="$script_dir/../../app/icons"
    fi
    for icon_name in 32x32.png 128x128.png 128x128@2x.png icon.png; do
        [ -r "$icons_dir/$icon_name" ] || {
            printf 'error: missing icon: %s/%s\n' "$icons_dir" "$icon_name" >&2
            exit 1
        }
    done

    command -v openssl >/dev/null 2>&1 || {
        printf 'error: openssl is required to sign the release tarball\n' >&2
        exit 1
    }

    arch=$(normalize_arch "$arch")
    mkdir -p "$out_dir"
    out_dir=$(CDPATH='' cd -- "$out_dir" && pwd)

    stage=$(mktemp -d)
    trap 'rm -rf -- "$stage"' EXIT INT TERM

    stem="friday-${version}-linux-${arch}"
    root="$stage/$stem"
    mkdir -p \
        "$root/bin" \
        "$root/share/applications" \
        "$root/share/icons/hicolor/32x32/apps" \
        "$root/share/icons/hicolor/128x128/apps" \
        "$root/share/icons/hicolor/256x256/apps" \
        "$root/share/icons/hicolor/512x512/apps"

    cp "$binary" "$root/bin/friday"
    chmod 0755 "$root/bin/friday"

    cp "$icons_dir/32x32.png" "$root/share/icons/hicolor/32x32/apps/friday.png"
    cp "$icons_dir/128x128.png" "$root/share/icons/hicolor/128x128/apps/friday.png"
    cp "$icons_dir/128x128@2x.png" "$root/share/icons/hicolor/256x256/apps/friday.png"
    cp "$icons_dir/icon.png" "$root/share/icons/hicolor/512x512/apps/friday.png"
    chmod 0644 \
        "$root/share/icons/hicolor/32x32/apps/friday.png" \
        "$root/share/icons/hicolor/128x128/apps/friday.png" \
        "$root/share/icons/hicolor/256x256/apps/friday.png" \
        "$root/share/icons/hicolor/512x512/apps/friday.png"

    write_desktop_entry "$root/share/applications/friday.desktop"

    tarball="$out_dir/${stem}.tar.gz"
    COPYFILE_DISABLE=1 tar -C "$stage" -czf "$tarball" "$stem"
    sha256_file "$tarball" > "${tarball}.sha256"
    openssl pkeyutl -sign -inkey "$key_file" -rawin -in "$tarball" -out "${tarball}.sig"
    printf '%s\n' "$version" > "$out_dir/latest.txt"

    printf '%s\n' "$tarball"
    printf '%s\n' "${tarball}.sha256"
    printf '%s\n' "${tarball}.sig"
    printf '%s\n' "$out_dir/latest.txt"
}

main "$@"
