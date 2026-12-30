#!/usr/bin/env bash
# omarchy-fedora-minimal installer
#
# Turns a fresh *minimal* Fedora (no desktop, no login manager) into a
# Hyprland + Omarchy desktop. Run it as your normal user (not root) from a
# clone of this repository:
#
#   git clone https://github.com/<you>/omarchy-fedora-minimal
#   cd omarchy-fedora-minimal && ./install.sh
#
# Safe to run again: every step checks what is already done.
set -Eeuo pipefail
trap 'echo "ERROR: line $LINENO: $BASH_COMMAND" >&2' ERR

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
OMARCHY_REPO=${OMARCHY_REPO:-https://github.com/basecamp/omarchy.git}
OMARCHY_BRANCH=${OMARCHY_BRANCH:-quattro}
OMARCHY_PATH=$HOME/omarchy-src
SRC_DIR=$HOME/.local/src
SCREENSAVER_REPO=https://github.com/omacom/omarchy-screensaver
SCREENSAVER_REF=${SCREENSAVER_REF:-v1.3.1}
SPEEDTEST_REPO=https://github.com/omacom/omarchy-speedtest
SPEEDTEST_REF=${SPEEDTEST_REF:-v0.2.4}
FOLIO_REPO=https://github.com/omacom/folio

ASSUME_YES=0
OPT_NVIDIA=auto     # auto | yes | no
OPT_KERNEL=ask      # ask | yes | no   (CachyOS kernel)
OPT_AUTOLOGIN=ask   # ask | yes | no
OPT_BUILD=1         # build screensaver, speedtest, folio from source
OPT_BROWSER=ask     # ask | brave-origin | firefox | none

usage() {
  cat <<'EOF'
Usage: ./install.sh [options]

  -y, --yes               accept the defaults, ask nothing
      --nvidia=auto|yes|no   NVIDIA driver (default: auto = only if an NVIDIA GPU is found)
      --cachyos-kernel       install the CachyOS kernel (COPR bieszczaders)
      --no-cachyos-kernel    keep the stock Fedora kernel
      --autologin            log in automatically on tty1 (no password at boot!)
      --no-autologin         keep the normal login prompt
      --skip-build           do not build screensaver, speedtest and folio
      --browser=NAME         brave-origin | firefox | none (default: ask; a minimal Fedora has no browser)
  -h, --help              this text
EOF
}

for arg in "$@"; do
  case $arg in
    -y | --yes) ASSUME_YES=1 ;;
    --nvidia=*) OPT_NVIDIA=${arg#*=} ;;
    --cachyos-kernel) OPT_KERNEL=yes ;;
    --no-cachyos-kernel) OPT_KERNEL=no ;;
    --autologin) OPT_AUTOLOGIN=yes ;;
    --no-autologin) OPT_AUTOLOGIN=no ;;
    --skip-build) OPT_BUILD=0 ;;
    --browser=*) OPT_BROWSER=${arg#*=} ;;
    -h | --help) usage; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; usage >&2; exit 2 ;;
  esac
done
case $OPT_BROWSER in ask | brave-origin | firefox | none) ;; *) echo "--browser must be brave-origin, firefox or none" >&2; exit 2 ;; esac
case $OPT_NVIDIA in auto | yes | no) ;; *) echo "--nvidia must be auto, yes or no" >&2; exit 2 ;; esac

log() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33mWARN: %s\033[0m\n' "$*" >&2; }
die() { printf '\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

# confirm "question" default(y|n)
confirm() {
  local question=$1 default=${2:-n} answer hint
  if (( ASSUME_YES )) || [[ ! -t 0 ]]; then
    [[ $default == y ]]
    return
  fi
  [[ $default == y ]] && hint="Y/n" || hint="y/N"
  read -r -p "$question [$hint] " answer
  answer=${answer:-$default}
  [[ $answer =~ ^[Yy] ]]
}

# decide "yes|no|ask" "question" default
decide() {
  case $1 in
    yes) return 0 ;;
    no) return 1 ;;
    *) confirm "$2" "$3" ;;
  esac
}

# install_file src dst [mode]: copy, keeping a .bak of a different existing file
install_file() {
  local src=$1 dst=$2 mode=${3:-644}
  mkdir -p "$(dirname "$dst")"
  if [[ -e $dst ]] && ! cmp -s "$src" "$dst"; then
    cp -a "$dst" "$dst.bak.$(date +%Y%m%d%H%M%S)"
  fi
  install -m "$mode" "$src" "$dst"
}

clone_ref() { # clone_ref url dir ref
  local url=$1 dir=$2 ref=$3
  if [[ -d $dir/.git ]]; then
    git -C "$dir" fetch --tags --quiet origin
  else
    mkdir -p "$(dirname "$dir")"
    git clone --quiet "$url" "$dir"
  fi
  if ! git -C "$dir" checkout --quiet "$ref" 2>/dev/null; then
    warn "$ref not found in $url, using its default branch"
  fi
}

# ---------------------------------------------------------------- checks ----
preflight() {
  log "Checking the system"
  (( EUID != 0 )) || die "Run as your normal user, not root. The script uses sudo where needed."
  [[ -r /etc/os-release ]] || die "Cannot read /etc/os-release"
  # shellcheck disable=SC1091
  . /etc/os-release
  [[ ${ID:-} == fedora ]] || die "This installer is for Fedora (found: ${ID:-unknown})."
  echo "Fedora ${VERSION_ID:-?} detected."
  [[ -d /sys/firmware/efi ]] || warn "Not booted in UEFI mode; the NVIDIA/GRUB steps were only tested on UEFI."
  command -v sudo >/dev/null || die "sudo is required."
  sudo -v
  curl -fsI https://github.com >/dev/null || die "No network (cannot reach github.com)."
  for d in bin shims config systemd-user system; do
    [[ -d $REPO_DIR/$d ]] || die "Run this script from inside the repository (missing $d/)."
  done
}

# ----------------------------------------------------------------- repos ----
install_prereqs() {
  # A minimal Fedora has no tar/gzip/xz; later steps (starship, fonts, lspci) need them.
  log "Installing base tools"
  sudo dnf install -y tar gzip xz zstd curl git unzip pciutils
}

setup_repos() {
  log "Enabling RPM Fusion and COPR repositories"
  local fedora
  fedora=$(rpm -E %fedora)
  if ! rpm -q rpmfusion-free-release rpmfusion-nonfree-release >/dev/null 2>&1; then
    sudo dnf install -y \
      "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-${fedora}.noarch.rpm" \
      "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-${fedora}.noarch.rpm"
  fi
  sudo dnf install -y dnf5-plugins
  # sdegler/hyprland: Hyprland and its libraries. errornointernet/quickshell: Quickshell.
  local copr
  for copr in sdegler/hyprland errornointernet/quickshell; do
    sudo dnf copr enable -y "$copr" ||
      die "Could not enable COPR $copr (it may not support Fedora $fedora yet)."
  done
}

install_packages() {
  log "Installing packages"
  local -a pkgs=(
    # Hyprland and the Wayland desktop pieces
    hyprland hyprlock hypridle hyprpaper hyprpicker xdg-desktop-portal-hyprland
    quickshell foot grim slurp wl-clipboard xdg-utils
    # night light (Super+Alt+Space menu) and screen recording (CPU fallback of Omarchy)
    hyprsunset wf-recorder
    # shell and command line tools
    fish fzf zoxide eza bat btop fd-find fastfetch jq socat neovim git curl unzip
    inotify-tools pciutils ImageMagick python3-gobject
    # system services
    NetworkManager NetworkManager-tui bluez power-profiles-daemon fwupd
    # fonts and input
    google-noto-sans-fonts google-noto-color-emoji-fonts google-noto-sans-cjk-fonts
    google-noto-sans-bengali-fonts google-noto-serif-bengali-fonts
    fcitx5 fcitx5-configtool fcitx5-gtk fcitx5-qt
    # build tools for the screensaver, speedtest and folio
    gcc-c++ make cmake pkgconf-pkg-config rust cargo golang
    libxkbcommon-devel fontconfig-devel wayland-devel
    qt6-qtbase-devel qt6-qtbase-private-devel qt6-qtdeclarative-devel
    qt6-qtimageformats qt6-qtmultimedia
  )
  sudo dnf install -y "${pkgs[@]}"
  sudo systemctl enable --now bluetooth.service power-profiles-daemon.service 2>/dev/null || true
}

# ---------------------------------------------------------------- kernel ----
setup_cachyos_kernel() {
  decide "$OPT_KERNEL" "Install the CachyOS kernel (from COPR bieszczaders)?" n || return 0
  log "Installing the CachyOS kernel"
  sudo dnf copr enable -y bieszczaders/kernel-cachyos
  sudo dnf install -y kernel-cachyos kernel-cachyos-devel-matched
  # Needed so the CachyOS kernel may load out-of-tree modules (NVIDIA) under SELinux.
  sudo setsebool -P domain_kernel_load_modules on

  # cachyos-settings brings its own zram/oomd setup, which conflicts with Fedora's
  # defaults. CachyOS documents removing them in the same transaction.
  sudo dnf copr enable -y bieszczaders/kernel-cachyos-addons
  local -a remove=()
  rpm -q zram-generator-defaults >/dev/null 2>&1 && remove+=(zram-generator-defaults)
  rpm -q systemd-oomd-defaults >/dev/null 2>&1 && remove+=(systemd-oomd-defaults)
  if ((${#remove[@]})); then
    sudo dnf do --action=remove "${remove[@]}" --action=install cachyos-settings ||
      warn "cachyos-settings not installed (the CachyOS kernel itself is fine without it)"
  else
    sudo dnf install -y cachyos-settings ||
      warn "cachyos-settings not installed (the CachyOS kernel itself is fine without it)"
  fi
  sudo dracut -f --regenerate-all || true
}

# ---------------------------------------------------------------- nvidia ----
nvidia_gpu_line() { lspci -nn | grep -Ei '(vga|3d|display).*nvidia' | head -n1 || true; }

setup_nvidia() {
  local gpu
  gpu=$(nvidia_gpu_line)
  case $OPT_NVIDIA in
    no) return 0 ;;
    auto) [[ -n $gpu ]] || { log "No NVIDIA GPU found, skipping the NVIDIA driver (AMD/Intel use the kernel drivers)"; return 0; } ;;
    yes) ;;
  esac
  log "Installing the NVIDIA driver (RPM Fusion akmod): ${gpu:-forced}"

  # Open kernel modules for Turing (RTX 20 / GTX 16) and newer; older cards need the closed ones.
  if [[ $gpu =~ RTX|GTX\ 16|TU1[0-9]{2}|GA1[0-9]{2}|AD1[0-9]{2}|GB[0-9]{3} ]]; then
    echo '%_with_kmod_nvidia_open 1' | sudo tee /etc/rpm/macros.nvidia-kmod >/dev/null
    echo "Using the open NVIDIA kernel modules."
  else
    warn "GPU not recognised as Turing or newer: using the closed NVIDIA modules."
  fi

  sudo dnf install -y akmod-nvidia xorg-x11-drv-nvidia-cuda
  # Kernel headers for the stock kernel (the CachyOS step installs its own).
  sudo dnf install -y kernel-devel-matched || warn "kernel-devel-matched not installed; akmods may fail for the stock kernel"

  echo 'options nvidia_drm modeset=1 fbdev=1' | sudo tee /etc/modprobe.d/nvidia-drm.conf >/dev/null
  local args="rd.driver.blacklist=nouveau,nova_core modprobe.blacklist=nouveau,nova_core nvidia-drm.modeset=1 nvidia-drm.fbdev=1"
  sudo grubby --update-kernel=ALL --args="$args"
  if [[ -f /etc/default/grub ]] && ! grep -q 'nvidia-drm.modeset=1' /etc/default/grub; then
    sudo sed -i "s|^GRUB_CMDLINE_LINUX=\"\(.*\)\"|GRUB_CMDLINE_LINUX=\"\1 $args\"|" /etc/default/grub
  fi

  log "Building the NVIDIA module for every installed kernel (a few minutes)"
  local kdir kver
  for kdir in /lib/modules/*/; do
    kver=$(basename "$kdir")
    sudo akmods --force --kernels "$kver" || warn "akmods failed for $kver"
  done
  sudo dracut --force --regenerate-all
  for kdir in /lib/modules/*/; do
    kver=$(basename "$kdir")
    if modinfo -k "$kver" nvidia >/dev/null 2>&1; then
      echo "  nvidia module OK for $kver"
    else
      warn "no nvidia module for $kver; do not boot that kernel until 'sudo akmods --force --kernels $kver' works"
    fi
  done
}

# ------------------------------------------------------------ login/tty -----
setup_tty() {
  log "Setting up the tty1 login"
  # kmscon holds the DRM device and makes Hyprland fail to start: use plain getty.
  sudo systemctl mask kmsconvt@tty1.service
  sudo systemctl enable getty@tty1.service
  if decide "$OPT_AUTOLOGIN" "Log in automatically on tty1 (no password at boot; use disk encryption)?" n; then
    sudo mkdir -p /etc/systemd/system/getty@tty1.service.d
    sudo tee /etc/systemd/system/getty@tty1.service.d/autologin.conf >/dev/null <<EOF
[Service]
ExecStart=
ExecStart=-/usr/sbin/agetty --autologin $USER --noclear %I \$TERM
EOF
    sudo systemctl daemon-reload
  fi
}

# --------------------------------------------------------------- omarchy ----
setup_omarchy() {
  log "Getting Omarchy ($OMARCHY_BRANCH branch)"
  if [[ -d $OMARCHY_PATH/.git ]]; then
    echo "$OMARCHY_PATH already exists, leaving it as it is (update with omarchy-fedora-update)."
  else
    git clone --branch "$OMARCHY_BRANCH" "$OMARCHY_REPO" "$OMARCHY_PATH"
  fi

  log "Installing the Fedora layer"
  mkdir -p "$HOME/.local/bin" "$HOME/.local/share/omarchy-fedora/bin" "$HOME/.config/omarchy-fedora"

  local f
  for f in "$REPO_DIR"/bin/*; do install_file "$f" "$HOME/.local/bin/$(basename "$f")" 755; done
  install_file "$REPO_DIR/shims/lib.sh" "$HOME/.local/share/omarchy-fedora/lib.sh" 644
  for f in "$REPO_DIR"/shims/bin/*; do
    install_file "$f" "$HOME/.local/share/omarchy-fedora/bin/$(basename "$f")" 755
  done
  [[ -f $HOME/.config/omarchy-fedora/pkgmap ]] || install_file "$REPO_DIR/config/pkgmap" "$HOME/.config/omarchy-fedora/pkgmap"
  install_file "$REPO_DIR/config/omarchy/omarchy-menu.jsonc" "$HOME/.config/omarchy/extensions/omarchy-menu.jsonc"

  # Omarchy's own default configs, never overwriting what is already there.
  mkdir -p "$HOME/.config"
  cp -r --update=none "$OMARCHY_PATH"/config/. "$HOME/.config/"

  # Terminal and shell
  install_file "$REPO_DIR/config/foot/foot.ini" "$HOME/.config/foot/foot.ini"
  install_file "$REPO_DIR/config/fish/config.fish" "$HOME/.config/fish/config.fish"

  # Login shell: environment + start Hyprland on tty1 (managed block, safe to re-run)
  local profile=$HOME/.bash_profile
  touch "$profile"
  sed -i '/^# >>> omarchy-fedora-minimal >>>$/,/^# <<< omarchy-fedora-minimal <<<$/d' "$profile"
  cat >>"$profile" <<'EOF'
# >>> omarchy-fedora-minimal >>>
export OMARCHY_PATH=$HOME/omarchy-src
export PATH=$HOME/.local/share/omarchy-fedora/bin:$HOME/.local/bin:$OMARCHY_PATH/bin:$PATH
if [ -z "$WAYLAND_DISPLAY" ] && [ "$XDG_VTNR" = "1" ]; then
  Hyprland
fi
# <<< omarchy-fedora-minimal <<<
EOF

  # Hyprland autostart: start the user services Omarchy needs (there is no uwsm session here)
  local autostart=$HOME/.config/hypr/autostart.lua
  if ! grep -q 'omarchy-sleep-lock.service' "$autostart" 2>/dev/null; then
    cat >>"$autostart" <<'EOF'

-- omarchy-fedora-minimal: start Omarchy user services (no graphical-session.target here)
hl.on("hyprland.start", function()
  hl.exec_cmd("sleep 3 && systemctl --user import-environment WAYLAND_DISPLAY HYPRLAND_INSTANCE_SIGNATURE OMARCHY_PATH PATH && systemctl --user daemon-reload && systemctl --user start omarchy-sleep-lock.service omarchy-clock-resync.timer")
end)
EOF
  fi

  # systemd user units from Omarchy, plus our drop-ins that fix the paths
  local unit_dir=$HOME/.config/systemd/user unit
  mkdir -p "$unit_dir"
  for unit in omarchy-sleep-lock.service omarchy-clock-resync.service omarchy-clock-resync.timer; do
    ln -sfn "$OMARCHY_PATH/default/systemd/user/$unit" "$unit_dir/$unit"
  done
  cp -r "$REPO_DIR"/systemd-user/*.d "$unit_dir/"

  # System files: lock-screen PAM service and the About page config
  sudo install -Dm644 "$REPO_DIR/system/omarchy-lock-password" /etc/pam.d/omarchy-lock-password
  sudo install -Dm644 "$OMARCHY_PATH/etc/fastfetch/config.jsonc" /etc/fastfetch/config.jsonc
  mkdir -p "$HOME/.config/omarchy/branding"
  [[ -f $HOME/.config/omarchy/branding/about.txt ]] || cp "$OMARCHY_PATH/icon.txt" "$HOME/.config/omarchy/branding/about.txt"
}

# ----------------------------------------------------------------- fonts ----
setup_fonts() {
  log "Installing fonts"
  local fontdir=$HOME/.local/share/fonts
  mkdir -p "$fontdir/omarchy" "$HOME/.config/fontconfig/conf.d"

  local ttf
  ttf=$(find "$OMARCHY_PATH" -name omarchy.ttf -print -quit 2>/dev/null || true)
  if [[ -n $ttf ]]; then
    cp "$ttf" "$fontdir/omarchy/omarchy.ttf"
  else
    warn "omarchy.ttf not found in the Omarchy checkout (some bar icons may be missing)"
  fi

  if ! fc-list | grep -qi 'JetBrainsMono Nerd Font'; then
    local tmp base sum
    tmp=$(mktemp -d)
    base=https://github.com/ryanoasis/nerd-fonts/releases/latest/download
    (
      cd "$tmp"
      curl -fLO "$base/JetBrainsMono.zip"
      if curl -fLO "$base/SHA-256.txt" && sum=$(grep ' JetBrainsMono.zip$' SHA-256.txt) && [[ -n $sum ]]; then
        echo "$sum" | sha256sum -c - || die "JetBrainsMono.zip checksum mismatch"
      else
        confirm "Could not verify the JetBrainsMono download. Install it anyway?" n || die "Aborted: unverified font download."
      fi
      mkdir -p "$fontdir/JetBrainsMono"
      unzip -oq JetBrainsMono.zip -d "$fontdir/JetBrainsMono"
    )
    rm -rf "$tmp"
  fi

  ln -sfn "$OMARCHY_PATH/default/fontconfig/conf.avail/50-omarchy.conf" "$HOME/.config/fontconfig/conf.d/50-omarchy.conf"
  fc-cache -f >/dev/null
}

# ------------------------------------------------------- starship prompt ----
setup_starship() {
  [[ -x $HOME/.local/bin/starship ]] && return 0
  command -v starship >/dev/null && return 0
  log "Installing starship (official release, checksum verified)"
  local tmp base file=starship-x86_64-unknown-linux-gnu.tar.gz
  tmp=$(mktemp -d)
  base=https://github.com/starship/starship/releases/latest/download
  (
    cd "$tmp"
    curl -fLO "$base/$file"
    curl -fLO "$base/$file.sha256"
    echo "$(cat "$file.sha256")  $file" | sha256sum -c - || die "starship checksum mismatch"
    tar -xzf "$file" -C "$HOME/.local/bin"
  )
  rm -rf "$tmp"
}

# ------------------------------------------------------ build from source ----
build_extras() {
  (( OPT_BUILD )) || { log "Skipping source builds (--skip-build)"; return 0; }
  mkdir -p "$SRC_DIR"

  log "Building omarchy-screensaver $SCREENSAVER_REF from source"
  clone_ref "$SCREENSAVER_REPO" "$SRC_DIR/omarchy-screensaver" "$SCREENSAVER_REF"
  make -C "$SRC_DIR/omarchy-screensaver"
  sudo install -Dm755 "$SRC_DIR/omarchy-screensaver/build/rust/release/omarchy-launch-screensaver" \
    /usr/lib/omarchy-screensaver/omarchy-screensaver
  [[ -f $HOME/.config/omarchy/branding/screensaver.txt ]] ||
    cp "$SRC_DIR/omarchy-screensaver/assets/screensaver.txt" "$HOME/.config/omarchy/branding/screensaver.txt"

  log "Building omarchy-speedtest $SPEEDTEST_REF from source"
  clone_ref "$SPEEDTEST_REPO" "$SRC_DIR/omarchy-speedtest" "$SPEEDTEST_REF"
  (cd "$SRC_DIR/omarchy-speedtest" && go build -o speedtest-bin .)
  sudo install -Dm755 "$SRC_DIR/omarchy-speedtest/speedtest-bin" /usr/lib/omarchy/speedtest

  log "Building the folio file manager"
  if clone_ref "$FOLIO_REPO" "$SRC_DIR/folio" HEAD &&
    cmake -S "$SRC_DIR/folio" -B "$SRC_DIR/folio/build" -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$HOME/.local" &&
    cmake --build "$SRC_DIR/folio/build" -j"$(nproc)" &&
    cmake --install "$SRC_DIR/folio/build"; then
    echo "folio installed."
  else
    warn "folio failed to build; the Files shortcut will not work until it is installed."
  fi
}

# --------------------------------------------------------------- browser ----
# A minimal Fedora has no web browser. Brave Origin is free on Linux and comes from
# Brave's own signed RPM repository; Firefox comes from the Fedora repositories.
setup_browser() {
  local choice=$OPT_BROWSER ans
  if [[ $choice == ask ]]; then
    if (( ASSUME_YES )) || [[ ! -t 0 ]]; then
      choice=brave-origin
    else
      echo
      echo "A minimal Fedora has no web browser. Install one?"
      echo "  1) Brave Origin  (default; free on Linux, Brave's official repository)"
      echo "  2) Firefox       (Fedora repository)"
      echo "  3) none"
      read -r -p "Choice [1/2/3]: " ans
      case ${ans:-1} in 1) choice=brave-origin ;; 2) choice=firefox ;; *) choice=none ;; esac
    fi
  fi
  case $choice in
    none) return 0 ;;
    firefox)
      log "Installing Firefox"
      sudo dnf install -y firefox || warn "Firefox was not installed"
      ;;
    brave-origin)
      log "Installing Brave Origin from Brave's official repository"
      [[ -f /etc/yum.repos.d/brave-browser.repo ]] ||
        sudo dnf config-manager addrepo --from-repofile=https://brave-browser-rpm-release.s3.brave.com/brave-browser.repo ||
        { warn "could not add the Brave repository"; return 0; }
      # No -y here on purpose (unless --yes): dnf asks to trust Brave's signing key,
      # so you see it. Accept only if the prompt names Brave's repository.
      if (( ASSUME_YES )); then
        sudo dnf install -y brave-origin || warn "Brave Origin was not installed"
      else
        sudo dnf install brave-origin || warn "Brave Origin was not installed"
      fi
      ;;
  esac
}

# ----------------------------------------------------------------- themes ----
# omarchy-theme-core applies themes. Omarchy ships it as a Go program in its own
# repository (cmd/omarchy-theme); on Arch the package installs it, here we build it.
build_theme_core() {
  log "Building omarchy-theme-core (applies Omarchy themes)"
  local bin=$HOME/.local/share/omarchy-fedora/bin s
  mkdir -p "$bin"
  (cd "$OMARCHY_PATH/cmd/omarchy-theme" && go build -o "$bin/omarchy-theme-core" .) ||
    die "could not build omarchy-theme-core (needs the golang package and network access)"
  # These two theme extras call Arch-only scripts in /usr/bin through sudo (browser
  # policy, boot splash). Replace them with no-ops so theme changes stay quiet.
  for s in omarchy-theme-set-browser omarchy-theme-set-splash; do
    printf '#!/bin/bash\n# no-op on Fedora: the Arch version needs root scripts in /usr/bin\nexit 0\n' >"$bin/$s"
    chmod 755 "$bin/$s"
  done
}

# Theme wallpapers are not in the Omarchy git repository: they are a separate MIT-licensed
# package (github.com/omacom/omarchy-themes-backgrounds). Download it from the official
# Omarchy package repo, verify its SHA-256 and copy the images to /usr/share/omarchy.
install_backgrounds() {
  log "Installing theme wallpapers (omarchy-themes-backgrounds, checksum verified)"
  local base=https://pkgs.omarchy.org/stable/x86_64 tmp
  tmp=$(mktemp -d)
  if (
    cd "$tmp" || exit 1
    curl -fsSL "$base/omarchy.db" -o omarchy.db || exit 1
    entry=$(tar --zstd -tf omarchy.db | grep -E '^omarchy-themes-backgrounds-[^/]+/desc$' | head -n1) || exit 1
    [[ -n $entry ]] || exit 1
    tar --zstd -xOf omarchy.db "$entry" >desc || exit 1
    file=$(awk '/^%FILENAME%$/{getline; print; exit}' desc)
    sum=$(awk '/^%SHA256SUM%$/{getline; print; exit}' desc)
    [[ -n $file && -n $sum ]] || exit 1
    curl -fSL "$base/$file" -o "$file" || exit 1
    echo "$sum  $file" | sha256sum -c - || exit 1
    tar --zstd -xf "$file" usr || exit 1
    sudo mkdir -p /usr/share/omarchy /usr/share/licenses || exit 1
    sudo cp -r usr/share/omarchy/themes /usr/share/omarchy/ || exit 1
    sudo cp -r usr/share/licenses/omarchy-themes-backgrounds /usr/share/licenses/ || exit 1
  ); then
    echo "Wallpapers installed."
  else
    warn "could not install the theme wallpapers; themes will work but without their pictures."
  fi
  rm -rf "$tmp"
}

# --------------------------------------------------------------- finishing ----
finish() {
  log "Final touches"
  export OMARCHY_PATH
  export PATH="$HOME/.local/share/omarchy-fedora/bin:$HOME/.local/bin:$OMARCHY_PATH/bin:$PATH"
  # The first-run provisioning step is Arch-specific; mark it done so it stops retrying.
  omarchy-done mark first-run-user || warn "could not mark first-run as done"
  omarchy-theme-set "Catppuccin" || warn "could not apply the default theme now; pick one from the menu after login"
  systemctl --user daemon-reload 2>/dev/null || true

  cat <<EOF

Done. Next steps:
  1. Reboot.
  2. Log in on tty1: Hyprland starts by itself.
  3. Menu: Super+Alt+Space.  Update everything later with: omarchy-fedora-update
EOF
  if [[ -n $(nvidia_gpu_line) && $OPT_NVIDIA != no ]]; then
    echo "  NVIDIA: if the screen stays black on the first boot, wait a minute and reboot once more (the driver module may still be building)."
  fi
}

main() {
  preflight
  install_prereqs
  setup_repos
  setup_cachyos_kernel
  setup_nvidia
  install_packages
  setup_tty
  setup_omarchy
  build_theme_core
  install_backgrounds
  setup_fonts
  setup_starship
  build_extras
  setup_browser
  finish
}

main "$@"
