# Friday Linux Installer and Packaging

Files in this directory:

- `install.sh` — POSIX `sh` one-line installer (`curl -fsSL https://friday.vastveit.dev/install | sh`).
- `build-tarball.sh` — packs a built `friday` binary and icons into a signed release tarball.
- `PKGBUILD` / `.SRCINFO` — AUR `friday-bin` package installing the same files system-wide.

## Release Tarball Layout

Archive name: `friday-<version>-linux-<arch>.tar.gz` (currently `x86_64` and `aarch64`).

Companion release files served from the same base URL:

- `latest.txt` — single line containing `<version>` (e.g. `0.1.0`)
- `friday-<version>-linux-<arch>.tar.gz` — release archive
- `friday-<version>-linux-<arch>.tar.gz.sha256` — SHA-256 digest (`<hex>  <filename>`)
- `friday-<version>-linux-<arch>.tar.gz.sig` — raw 64-byte Ed25519 signature over the `.tar.gz` bytes

Archive contents:

```text
friday-<version>-linux-<arch>/
├── bin/
│   └── friday
└── share/
    ├── applications/
    │   └── friday.desktop
    └── icons/
        └── hicolor/
            ├── 32x32/apps/friday.png
            ├── 128x128/apps/friday.png
            ├── 256x256/apps/friday.png
            └── 512x512/apps/friday.png
```

`friday.desktop` carries both KWin permission keys required for silent screenshots and input on KDE Plasma Wayland:

- `X-KDE-DBUS-Restricted-Interfaces=org.kde.KWin.ScreenShot2`
- `X-KDE-Wayland-Interfaces=org_kde_kwin_fake_input`

The app-menu entry also registers the `friday://` link that sign-in returns through (`MimeType=x-scheme-handler/friday;` and `Exec=<binary> %u`). KWin still matches the entry with the `%u` argument; the start-at-login entry carries neither.

For per-user installs, `install.sh` rewrites `Exec=` to the exact canonical absolute path of the installed binary (`~/.local/bin/friday`), because KWin matches `/proc/<pid>/exe` against the canonicalized first token of `Exec=`.

## Signature Verification

Release tarballs are signed with Ed25519 via OpenSSL (`openssl pkeyutl -sign -inkey <priv.pem> -rawin`) and verified before extraction (`openssl pkeyutl -verify -pubin -inkey <pub.pem> -rawin`). `install.sh` embeds the public key in one constant (`FRIDAY_PUBKEY_PEM`) and fails closed if `openssl` is missing or verification fails.
