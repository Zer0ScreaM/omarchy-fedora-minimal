PKGMAP="$HOME/.config/omarchy-fedora/pkgmap"
PROTECTED_RE='^(hyprland.*|quickshell.*|kernel.*|nvidia.*|akmod-.*|xorg-x11-drv-nvidia.*|dnf.*|rpm|systemd.*|sudo|bash|glibc|mesa-.*)$'
CRITICAL_RE='hyprland|quickshell|akmod-nvidia|kernel-cachyos|xorg-x11-drv-nvidia'
map_pkg() {
  local m
  m=$(awk -F= -v k="$1" '$1==k {print $2; exit}' "$PKGMAP" 2>/dev/null)
  echo "${m:-$1}"
}
is_installed() {
  rpm -q -- "$1" >/dev/null 2>&1 || rpm -q --whatprovides -- "$1" >/dev/null 2>&1
}
