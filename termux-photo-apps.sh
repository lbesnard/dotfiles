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
#   WITH_T3MUJIN=1           film emulation styles (t3mujinpack, from its master branch) for darktable
#   WITH_STORE_STYLES=1      the community styles from the darktable store (martinus-523/darktable-store-data),
#                            ~330 of them, each named "<pack>|<style>" so darktable groups them by pack.
#                            A copy is kept in /root/darktable-styles-import (proot) for a manual import (Ctrl+A).
#                            Module presets (.dtpreset, e.g. bovender) are copied to /root/darktable-presets-import
#                            inside the proot: import them from a module's presets menu in the darkroom
#   FORCE_CONFIG=1           re-apply config/darktable/darktablerc.termux (otherwise applied once, old one kept as .bak)
#   PHOTOS_DIR=/storage/XXXX-XXXX   what the launchers expose as /mnt/photos (default: first removable volume
#                                   under /storage, else /storage/emulated/0/Pictures)

set -eu

DISTRO="${DISTRO:-debian}"
DARKTABLE_FROM="${DARKTABLE_FROM:-appimage}"
WITH_DARKTABLE="${WITH_DARKTABLE:-1}"
WITH_DIGIKAM="${WITH_DIGIKAM:-1}"
WITH_T3MUJIN="${WITH_T3MUJIN:-1}"
T3MUJIN_REF="${T3MUJIN_REF:-master}"
WITH_STORE_STYLES="${WITH_STORE_STYLES:-1}"
FORCE_CONFIG="${FORCE_CONFIG:-0}"
DOTFILES_RAW_BASE="${DOTFILES_RAW_BASE:-https://raw.githubusercontent.com/lbesnard/dotfiles/main}"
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
    WITH_T3MUJIN="$WITH_T3MUJIN" T3MUJIN_REF="$T3MUJIN_REF" FORCE_CONFIG="$FORCE_CONFIG" \
    WITH_STORE_STYLES="$WITH_STORE_STYLES" \
    DOTFILES_RAW_BASE="$DOTFILES_RAW_BASE" \
    bash -s <<'GUEST'
set -eu
export DEBIAN_FRONTEND=noninteractive
log() { printf '\033[1;34m  ->\033[0m %s\n' "$*"; }

apt-get update
apt-get -y upgrade
# Common runtime: curl for the download, GL/X11/Qt-xcb libs the AppImage expects from the host,
# dbus (Qt/GTK apps want a session bus), fonts, and exiftool-friendly basics.
apt-get -y install --no-install-recommends \
    ca-certificates curl unzip bash dbus dbus-x11 fonts-dejavu-core adwaita-icon-theme \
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

if [ "$WITH_DARKTABLE" = 1 ]; then
    mkdir -p /mnt/photos /mnt/drive1 /mnt/drive2 /mnt/drive3 /mnt/drive4   # mount points the launchers bind drives to

    # t3mujinpack film emulations, from the repo's default branch and NOT the v0.6.0 release: the release's
    # black-and-white styles use the deprecated channelmixer module and render solid black in darktable 4.4+
    # (t3mujinpack issue #50). The repo files use channelmixerrgb and hierarchical names
    # ("t3mujinpack - Black and White|Ilford HP5 Plus 400"). darktable imports every .dtstyle found in its
    # shared styles/ folder at startup, skipping names it already has, so no GUI import is needed.
    if [ "$WITH_T3MUJIN" = 1 ]; then
        if [ -d /opt/darktable/usr/share/darktable ]; then
            styles=/opt/darktable/usr/share/darktable/styles
        else
            styles=/usr/share/darktable/styles
        fi
        log "t3mujinpack styles ($T3MUJIN_REF branch) -> $styles"
        tmp=$(mktemp -d)
        if curl -fsSL -o "$tmp/t3.tgz" "https://codeload.github.com/t3mujinpack/t3mujinpack/tar.gz/refs/heads/$T3MUJIN_REF"; then
            mkdir -p "$tmp/src" "$styles"
            tar -xzf "$tmp/t3.tgz" -C "$tmp/src" --strip-components=1
            rm -f "$styles"/t3mujin*.dtstyle
            find "$tmp/src" -maxdepth 1 -name 't3mujinpack*.dtstyle' -exec cp -t "$styles" {} +
            echo "  $(ls "$styles" | grep -c '^t3mujin') styles installed"
        else
            echo "  could not download the t3mujinpack repo; skipping" >&2
        fi
        rm -rf "$tmp"

        # Styles already imported from the old v0.6.0 release have flat names ("... - Black and White - X")
        # and are still black. darktable never overwrites an existing name, so delete them from its database
        # (quit darktable first). The fixed styles have '|' in their names and are not touched.
        db=/root/.config/darktable/data.db
        if [ -s "$db" ]; then
            apt-get -y install --no-install-recommends sqlite3 >/dev/null
            old=$(sqlite3 "$db" "select count(*) from styles where name like 't3mujinpack - %' and name not like '%|%'" 2>/dev/null || echo "?")
            if [ "$old" != 0 ] && [ "$old" != "?" ]; then
                log "removing $old old t3mujinpack styles from darktable's database (backup: data.db.bak-t3mujin)"
                [ -e "$db.bak-t3mujin" ] || cp "$db" "$db.bak-t3mujin"
                sqlite3 "$db" "delete from style_items where styleid in (select id from styles where name like 't3mujinpack - %' and name not like '%|%'); delete from styles where name like 't3mujinpack - %' and name not like '%|%';" \
                    || echo "  could not edit the database (is darktable still running?); quit it and re-run" >&2
            elif [ "$old" = "?" ]; then
                echo "  could not read the database (is darktable still running?); quit it and re-run" >&2
            fi
        fi
    fi

    # Community styles from the darktable store, built by bin/darktable-store-sync from this repo
    # (pinned commit in config/darktable/store.pins; DT_ONLY_STYLES=1 = styles only, nothing else).
    # Each style is renamed "<pack>|<name>", so darktable shows one group per pack and same-named
    # styles from different packs do not clash. They go into the same shared styles/ folder as
    # t3mujinpack above, so darktable imports them at startup, skipping names it already has.
    if [ "$WITH_STORE_STYLES" = 1 ]; then
        if [ -d /opt/darktable/usr/share/darktable ]; then
            styles=/opt/darktable/usr/share/darktable/styles
        else
            styles=/usr/share/darktable/styles
        fi
        log "darktable store styles -> $styles"
        apt-get -y install --no-install-recommends git perl >/dev/null
        tmp=$(mktemp -d)
        if curl -fsSL -o "$tmp/darktable-store-sync" "$DOTFILES_RAW_BASE/bin/darktable-store-sync" \
           && curl -fsSL -o "$tmp/store.pins" "$DOTFILES_RAW_BASE/config/darktable/store.pins"; then
            if DT_ONLY_STYLES=1 DT_STORE_PINS="$tmp/store.pins" DT_STORE_DIR="$tmp/store" \
               DT_IMPORT_DIR=/root/darktable-styles-import DT_CONFIG_DIR="$tmp/cfg" DT_EXTRA_STYLES_DIR=/nonexistent \
               DT_PRESETS_DIR=/root/darktable-presets-import \
               bash "$tmp/darktable-store-sync" >"$tmp/sync.log" 2>&1; then
                mkdir -p "$styles"
                rm -f "$styles"/*__*.dtstyle      # earlier store styles (pack__name.dtstyle); t3mujinpack files have no '__'
                find /root/darktable-styles-import -maxdepth 1 -name '*.dtstyle' -exec cp -t "$styles" {} +
                echo "  $(ls "$styles" | grep -c '__') store styles installed in $styles"
                echo "  also in /root/darktable-styles-import: in darktable, lighttable > styles > import, select all (Ctrl+A)"
            else
                echo "  store sync failed; skipping (last lines:)" >&2; tail -5 "$tmp/sync.log" >&2
            fi
        else
            echo "  could not download the store sync script from $DOTFILES_RAW_BASE; skipping" >&2
        fi
        rm -rf "$tmp"
    fi

    # darktablerc from the dotfiles repo (config/darktable/darktablerc.termux): applied once,
    # because darktable rewrites the file on exit and would lose later changes to a re-copy.
    cfg=/root/.config/darktable
    marker="$cfg/.dotfiles-config-applied"
    if [ "$FORCE_CONFIG" = 1 ] || [ ! -e "$marker" ]; then
        log "darktable config (darktablerc.termux)"
        mkdir -p "$cfg"
        if curl -fsSL -o /tmp/darktablerc.termux "$DOTFILES_RAW_BASE/config/darktable/darktablerc.termux"; then
            [ -e "$cfg/darktablerc" ] && cp "$cfg/darktablerc" "$cfg/darktablerc.bak"
            mv /tmp/darktablerc.termux "$cfg/darktablerc"
            touch "$marker"
        else
            echo "  could not download darktablerc.termux; keeping the current config" >&2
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
sd=$HOME/storage/shared                       # made by termux-setup-storage
[ -d "$sd" ] || sd=/storage/emulated/0
[ -d "$sd" ] || sd=$HOME

# Photo drive -> /mnt/photos (darktable's import dialog starts there). PHOTOS_DIR wins; else the first
# removable volume under /storage (SD card / USB stick: /storage/XXXX-XXXX); else the Pictures folder.
photos="${PHOTOS_DIR:-}"
# /storage itself is not listable from Termux (ls gives "Permission denied"), so a glob finds
# nothing. df still shows the mounted volumes, e.g. /storage/6165-6164.
vols=$(df 2>/dev/null | awk '{print $NF}' | grep -E '^/storage/[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}$')
[ -n "$photos" ] || photos=$(echo "$vols" | head -n1)
[ -n "$photos" ] || photos=$sd/Pictures
[ -d "$photos" ] || photos=$sd
echo "photos: $photos -> /mnt/photos" >&2

# Every removable volume is also bound as /mnt/drive1..4, so a second card is visible too.
binds="--bind $sd:/sdcard --bind $photos:/mnt/photos"
n=0
for v in $vols; do
    n=$((n + 1))
    [ "$n" -le 4 ] || break
    binds="$binds --bind $v:/mnt/drive$n"
    echo "drive$n: $v -> /mnt/drive$n" >&2
done
ls "$photos" >/dev/null 2>&1 || echo "warning: cannot read $photos from Termux (storage permission?)" >&2

[ $# -gt 0 ] || set -- bash
# dbus/Qt refuse a world-writable XDG_RUNTIME_DIR (/tmp), so make a private one (0700) first;
# openbox (installed above) is started once per X session and maximises the windows.
# The "dbus-daemon: Failed to set fd limit" warning is harmless in proot.
exec proot-distro login "$DISTRO" --shared-tmp $binds -- env \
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
2. Photos: run  termux-setup-storage  once. A USB stick / SD card (/storage/XXXX-XXXX, exFAT or FAT32)
   is bound to /mnt/photos, where darktable's import dialog starts (and every drive to /mnt/drive1..4);
   internal storage is /sdcard.
   Another folder:  PHOTOS_DIR=/some/path darktable-x11
3. Start:  darktable-x11   or   digikam-x11     (a shell inside Debian:  debian-x11)

It is software-rendered (no GPU in proot), so expect darktable/digiKam to be slow on big RAW files.
Keep your library database inside the guest (/root), not on /sdcard: SQLite is much slower there.
EOF
