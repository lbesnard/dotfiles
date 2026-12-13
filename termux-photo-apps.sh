#!/data/data/com.termux/files/usr/bin/sh
#
# Install darktable and digiKam on Termux (Android, aarch64) inside a Debian proot, displayed
# through Termux:X11. Neither app exists as a Termux package, and Termux is bionic, so glibc
# binaries (AppImages, Debian packages) only run inside a proot-distro guest.
#
#   darktable  official aarch64 AppImage (needs glibc >= 2.39, so Debian 13 'trixie'), or apt
#   digiKam    Debian package (digiKam publishes no aarch64 AppImage, only x86_64)
#
# AppImages need FUSE, which proot does not have, so darktable is extracted once
# (--appimage-extract) and its AppRun is started directly.
#
# Usage (inside Termux):
#   curl -fsSL https://raw.githubusercontent.com/lbesnard/dotfiles/main/termux-photo-apps.sh | sh
#
# Also needed once, by hand: the Termux:X11 Android app (the display), from
#   https://github.com/termux/termux-x11/releases  (the "nightly" tag, termux-x11-*-release.apk)
#
# Then start the apps from a Termux shell:  darktable-x11   /   digikam-x11   /   debian-x11 [cmd]
#
# Env:
#   DISTRO=debian            proot-distro alias to use
#   DARKTABLE_FROM=appimage  or "apt" (older, but no AppImage tricks)
#   WITH_DARKTABLE=1 WITH_DIGIKAM=1   set to 0 to skip one of them

set -eu

DISTRO="${DISTRO:-debian}"
DARKTABLE_FROM="${DARKTABLE_FROM:-appimage}"
WITH_DARKTABLE="${WITH_DARKTABLE:-1}"
WITH_DIGIKAM="${WITH_DIGIKAM:-1}"
BIN_DIR="$HOME/.local/bin"   # not ~/bin: that one is a symlink into the dotfiles repo

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

command -v pkg >/dev/null || die "pkg not found: this script is for Termux only"
[ "$(uname -m)" = aarch64 ] || die "aarch64 only (this device reports $(uname -m))"
case "$DARKTABLE_FROM" in appimage|apt) ;; *) die "DARKTABLE_FROM must be appimage or apt" ;; esac

# --- 1. Termux side ----------------------------------------------------------
log "Installing proot-distro and the Termux:X11 server"
pkg update -y
pkg install -y x11-repo
pkg install -y proot-distro termux-x11-nightly procps

# Ask proot-distro itself: its storage layout changed between versions (5.x has named containers).
if proot-distro login "$DISTRO" -- true >/dev/null 2>&1; then
    log "$DISTRO proot already installed"
else
    log "Installing the $DISTRO proot (a few hundred MB)"
    proot-distro install "$DISTRO"
fi

# --- 2. inside the guest -----------------------------------------------------
# Runs as root in the proot. Quoted heredoc: nothing is expanded by the Termux shell.
log "Installing packages inside $DISTRO"
proot-distro login "$DISTRO" --shared-tmp -- env \
    WITH_DARKTABLE="$WITH_DARKTABLE" WITH_DIGIKAM="$WITH_DIGIKAM" DARKTABLE_FROM="$DARKTABLE_FROM" \
    bash -s <<'GUEST'
set -eu
export DEBIAN_FRONTEND=noninteractive
log() { printf '\033[1;34m  ->\033[0m %s\n' "$*"; }

apt-get update
apt-get -y upgrade
# Common runtime: curl for the download, GL/X11/Qt-xcb libs the AppImage expects from the host,
# dbus (Qt/GTK apps want a session bus), fonts, and exiftool-friendly basics.
apt-get -y install --no-install-recommends \
    ca-certificates curl bash dbus dbus-x11 fonts-dejavu-core adwaita-icon-theme \
    libgl1 libglx-mesa0 libgl1-mesa-dri libegl1 libxkbcommon-x11-0 libxcb-cursor0 \
    libxcb-icccm4 libxcb-image0 libxcb-keysyms1 libxcb-render-util0 libxcb-xinerama0 \
    libxcb-xkb1 libsm6 libxrender1 libxi6 libgtk-3-0

# Window manager: without one X apps open small, undecorated and cannot be resized or maximised.
# openbox + a rule that maximises every window, so each app fills the Termux:X11 screen.
apt-get -y install --no-install-recommends openbox
mkdir -p /root/.config/openbox
if [ ! -s /root/.config/openbox/rc.xml ]; then
    sed '/<applications>/a <application name="*"><maximized>yes</maximized></application>' \
        /etc/xdg/openbox/rc.xml > /root/.config/openbox/rc.xml
fi

if [ "$WITH_DARKTABLE" = 1 ]; then
    if [ "$DARKTABLE_FROM" = apt ]; then
        log "darktable from apt"
        apt-get -y install darktable
    else
        glibc=$(ldd --version | sed -n '1s/.* //p')
        if [ "$(printf '2.39\n%s\n' "$glibc" | sort -V | head -n1)" != 2.39 ]; then
            echo "glibc $glibc is older than 2.39 (darktable AppImage needs Debian 13+); falling back to apt" >&2
            apt-get -y install darktable
        else
            log "darktable AppImage (aarch64), extracted to /opt/darktable"
            url=$(curl -fsSL https://api.github.com/repos/darktable-org/darktable/releases/latest \
                | grep -o 'https://[^"]*aarch64\.AppImage"' | tr -d '"' | head -n1)
            [ -n "$url" ] || { echo "could not find the aarch64 AppImage URL" >&2; exit 1; }
            echo "  $url"
            mkdir -p /opt && cd /opt
            curl -fL --progress-bar -o darktable.AppImage "$url"
            chmod +x darktable.AppImage
            rm -rf squashfs-root darktable
            # no FUSE in proot: unpack instead of mounting
            ./darktable.AppImage --appimage-extract >/dev/null
            mv squashfs-root darktable
            rm darktable.AppImage
            # A symlink breaks AppRun: it finds its apprun-hooks/ relative to $0. Use a wrapper instead.
            rm -f /usr/local/bin/darktable
            printf '#!/bin/sh\nexec /opt/darktable/AppRun "$@"\n' > /usr/local/bin/darktable
            chmod +x /usr/local/bin/darktable
        fi
    fi
fi

if [ "$WITH_DIGIKAM" = 1 ]; then
    log "digiKam from apt (large: pulls KDE libraries)"
    apt-get -y install digikam
fi
apt-get clean
GUEST

# --- 3. launchers ------------------------------------------------------------
log "Writing launchers into $BIN_DIR"
mkdir -p "$BIN_DIR"

# debian-x11 [cmd...]: start the X server if needed, open the Termux:X11 app, run cmd (default: a shell)
cat > "$BIN_DIR/debian-x11" <<'EOF'
#!/data/data/com.termux/files/usr/bin/sh
# Generated by termux-photo-apps.sh
DISTRO="${DISTRO:-@DISTRO@}"
if ! pgrep -f 'termux.x11 :0' >/dev/null 2>&1; then
    termux-x11 :0 >/dev/null 2>&1 &
    sleep 3
fi
am start --user 0 -n com.termux.x11/com.termux.x11.MainActivity >/dev/null 2>&1 \
    || echo "Could not open Termux:X11: install the app and switch to it by hand." >&2

# Android shared storage (Pictures, DCIM...) appears as /sdcard in the guest.
# Run termux-setup-storage once if it is empty.
bind=""
[ -d /storage/emulated/0 ] && bind="--bind /storage/emulated/0:/sdcard"

[ $# -gt 0 ] || set -- bash
# dbus/Qt refuse a world-writable XDG_RUNTIME_DIR (/tmp), so make a private one (0700) first;
# openbox (installed above) is started once per X session and maximises the windows.
# The "dbus-daemon: Failed to set fd limit" warning is harmless in proot.
exec proot-distro login "$DISTRO" --shared-tmp $bind -- env \
    DISPLAY=:0 XDG_RUNTIME_DIR=/tmp/runtime-root GDK_BACKEND=x11 QT_QPA_PLATFORM=xcb \
    QT_X11_NO_MITSHM=1 LIBGL_ALWAYS_SOFTWARE=1 \
    sh -c 'mkdir -p -m 700 "$XDG_RUNTIME_DIR"; pidof openbox >/dev/null || openbox >/dev/null 2>&1 &
           exec dbus-run-session -- "$@"' sh "$@"
EOF
sed -i "s|@DISTRO@|$DISTRO|" "$BIN_DIR/debian-x11"

cat > "$BIN_DIR/darktable-x11" <<'EOF'
#!/data/data/com.termux/files/usr/bin/sh
# Generated by termux-photo-apps.sh. No GPU/OpenCL in proot, so keep it off.
exec debian-x11 darktable --disable-opencl "$@"
EOF

cat > "$BIN_DIR/digikam-x11" <<'EOF'
#!/data/data/com.termux/files/usr/bin/sh
# Generated by termux-photo-apps.sh
exec debian-x11 digikam "$@"
EOF
chmod +x "$BIN_DIR/debian-x11" "$BIN_DIR/darktable-x11" "$BIN_DIR/digikam-x11"

log "Done."
cat <<EOF
1. Install the Termux:X11 app (the display) if you have not:
   https://github.com/termux/termux-x11/releases  -> termux-x11-*-release.apk (tag: nightly)
2. Optional, to reach your photos: run  termux-setup-storage  (they show up as /sdcard in the guest)
3. Start:  darktable-x11   or   digikam-x11     (a shell inside Debian:  debian-x11)

It is software-rendered (no GPU in proot), so expect darktable/digiKam to be slow on big RAW files.
Keep your library database inside the guest (/root), not on /sdcard: SQLite is much slower there.
EOF
