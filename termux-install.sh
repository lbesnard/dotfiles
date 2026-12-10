#!/data/data/com.termux/files/usr/bin/sh
#
# Bootstrap these dotfiles on Termux (Android). Plain `pkg`, no zerobrew:
# zerobrew binaries are glibc builds, Termux is bionic.
#
# Usage (inside Termux):
#   curl -fsSL https://raw.githubusercontent.com/lbesnard/dotfiles/main/termux-install.sh | sh
#
# If even `curl`/`git` fail with "cannot locate symbol ... libcurl/libssl", the packages
# are out of sync; run this first, then retry:
#   pkg update -y && pkg upgrade -y
#
# Env: DOTFILES_DIR (default: ~/dotfiles), DOTFILES_REPO

set -eu

DOTFILES_REPO="${DOTFILES_REPO:-https://github.com/lbesnard/dotfiles.git}"
DOTFILES_DIR="${DOTFILES_DIR:-$HOME/dotfiles}"

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

[ -n "${PREFIX:-}" ] && case "$PREFIX" in *com.termux*) ;; *) die "this script is for Termux only" ;; esac
command -v pkg >/dev/null || die "pkg not found: this script is for Termux only"

# --- 1. packages -------------------------------------------------------------
# A full upgrade first: a partial one (new git, old openssl) is what breaks
# git-remote-https with 'cannot locate symbol SSL_set_quic_tls_early_data_enabled'.
log "Updating Termux packages"
pkg update -y
pkg upgrade -y -o Dpkg::Options::=--force-confnew

# Core tools: must install, the setup is useless without them.
log "Installing core packages"
pkg install -y git curl zsh tmux perl python python-pip starship zoxide fzf openssh neovim age

# Extras (Termux equivalents of Fleet-Control's homebrew_packages.yml). Installed one by one
# so a package missing from the Termux repo is skipped instead of aborting the script.
# Not in Termux: act, angle-grinder, awscli (pip), mdcat, termshark, xclip (use termux-api), ueberzugpp.
EXTRAS="
    clang cmake ruby nodejs python
    autojump bat btop coreutils croc dust eza fd git-delta gh git-extras glow
    hexyl htop httpie hugo lazygit lazydocker lf lnav lsd mc ncdu p7zip poppler
    ranger rclone ripgrep sad taskwarrior the-silver-searcher tig tldr tree
    vim viu yazi yq
"
log "Installing extra packages"
skipped=""
for p in $EXTRAS; do
    pkg install -y "$p" >/dev/null 2>&1 && echo "  + $p" || skipped="$skipped $p"
done
[ -z "$skipped" ] || echo "  not installed (unavailable or failed):$skipped"

# pre-commit is not a Termux package, so it comes from pip. Needed before ./install, which
# enables the secrets git hooks. Non-fatal: ./secrets has a native git-hook fallback.
log "Installing pre-commit (pip)"
pip install pre-commit || echo "  pre-commit failed to install; continuing"

# --- 2. dotfiles -------------------------------------------------------------
if [ -d "$DOTFILES_DIR/.git" ]; then
    log "Updating dotfiles in $DOTFILES_DIR"
    git -C "$DOTFILES_DIR" pull --ff-only
else
    log "Cloning dotfiles into $DOTFILES_DIR"
    git clone --depth 1 "$DOTFILES_REPO" "$DOTFILES_DIR"
fi

# --- 3. link dotfiles -------------------------------------------------------
# Same entrypoint as every other machine: dotbot via ./install (needs python, installed above;
# it also fetches the submodules, shallowly).
log "Linking dotfiles (./install)"
"$DOTFILES_DIR/install"

# Termux uses the dedicated tmux local config (sources tmux.conf.ssh + phone tweaks)
ln -sfn "$HOME/.tmux.conf.termux" "$HOME/.tmux.conf.local"

# --- 4. default shell --------------------------------------------------------
if [ "$(basename "${SHELL:-}")" != zsh ]; then
    log "Setting zsh as the login shell"
    chsh -s zsh
fi

log "Done. Restart Termux (or run: exec zsh)."
echo "Optional: pkg install termux-services termux-api   # ssh-agent/sshd services, Android clipboard"
echo "tmux starts automatically; to disable: echo 'export TERMUX_NO_TMUX=1' >> ~/.zshenv"
