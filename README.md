![Desktop](screenshots/desktop.png)
# omarchy-fedora-minimal

[Omarchy](https://omarchy.org) on a **minimal Fedora**: no desktop environment, no login manager.
You log in on tty1 and Hyprland starts, with the Omarchy shell, themes, menu, lock screen,
screensaver, speed test and the rest. One `git clone` and one `./install.sh` on a fresh
minimal Fedora gets you there.

> Built together with **Claude** (Anthropic). The whole port, the fixes and this installer were
> worked out step by step with Claude on a real machine.

## Status, read this first

- Developed and tested on **Fedora 45**, UEFI, an Intel CPU with an **NVIDIA RTX 4060 Ti**,
  running from a USB pendrive.
- `install.sh` was assembled from the exact files and commands that work on that machine.
  A run on a completely fresh install has **not been confirmed yet**. If you try it, please
  open an issue and tell what worked and what did not.
- This is **not** a full copy of Omarchy. It covers the daily desktop (shell, themes, menu,
  lock, screensaver, speed test, file manager, update flow). Arch-only parts are replaced by
  small Fedora shims or left out (see "Not included").
- It is an experiment aimed at testing and personal use. There is **no login manager**.
  For a real install, use **disk encryption (LUKS)**, especially if you enable auto-login.

## What you get

- Hyprland (COPR `sdegler/hyprland`) and the Omarchy shell on Quickshell (COPR `errornointernet/quickshell`)
- Omarchy (`quattro` branch) kept in `~/omarchy-src`; our changes live **outside** it, so
  `git pull` never conflicts
- Lock screen (PAM service added), About page, screensaver and speed test built from the
  official Omarchy sources, `folio` file manager
- `foot` terminal and `fish` shell with `starship`, following the Omarchy theme colours
- Install menu with Fedora actions: **Package** (dnf) and **COPR** instead of pacman and AUR
- `omarchy-fedora-update`: updates Omarchy and, optionally, the system with dnf, with
  checks around the risky packages (kernel, NVIDIA, Hyprland, Quickshell, Qt, Mesa)
- Optional: CachyOS kernel (COPR `bieszczaders/kernel-cachyos`)
- Graphics: **NVIDIA** gets the RPM Fusion `akmod` driver (open modules for RTX 20 series and
  newer), only when an NVIDIA GPU is found. **AMD and Intel** use the drivers in the kernel
  and Mesa, nothing extra is installed.

## Install

1. Install Fedora (Everything netinst or Server) with **Minimal install** and a normal user
   with sudo rights. Use wired ethernet if you can.
2. After the first boot, as that user:

```bash
sudo dnf install -y git
git clone https://github.com/Zer0ScreaM/omarchy-fedora-minimal
cd omarchy-fedora-minimal
./install.sh
```

3. Reboot. Log in on tty1 and Hyprland starts. Menu: `Super+Alt+Space`.

Options (`./install.sh --help`):

| Option | Meaning |
|---|---|
| `-y`, `--yes` | accept defaults, ask nothing |
| `--nvidia=auto\|yes\|no` | NVIDIA driver (default: only when a GPU is found) |
| `--cachyos-kernel` / `--no-cachyos-kernel` | CachyOS kernel (asked, default no) |
| `--autologin` / `--no-autologin` | log in on tty1 without a password (asked, default no) |
| `--skip-build` | skip building the screensaver, speed test and folio |

The script is safe to run again. Files it replaces are saved as `*.bak.<timestamp>`.

## What the installer changes

It uses `sudo` for: dnf (packages, RPM Fusion and COPR repositories), `grubby` and `dracut`
(NVIDIA only), the files `/etc/pam.d/omarchy-lock-password`, `/etc/fastfetch/config.jsonc`,
`/etc/modprobe.d/nvidia-drm.conf` (NVIDIA only), `/etc/rpm/macros.nvidia-kmod` (NVIDIA only),
the tty1 login (masks `kmsconvt@tty1`, enables `getty@tty1`, optional auto-login) and two
binaries built from source into `/usr/lib/omarchy-screensaver/` and `/usr/lib/omarchy/`.
Everything else goes into your home directory. Read `install.sh`, it is short.

Downloads are checked: the starship and Nerd Font archives against the published SHA-256
sums; the screensaver, speed test and folio are built from their public source.

## Updating

```bash
omarchy-fedora-update            # Omarchy first, then asks about system updates
omarchy-fedora-update --check    # only look
omarchy-fedora-update --rollback # go back to the last good Omarchy state
```

It never runs Omarchy's Arch-specific migrations; it lists them so you can review them.

## Known limits

- The Hyprland COPR sometimes publishes packages in steps; dnf may skip a few updates for
  a while because of library version conflicts. Do not force them, they sort themselves out.
- Omarchy's "Snapshots" menu entry needs systemd-boot and is hidden with GRUB.
- Some Omarchy features that depend on Arch packages (for example parts of the Install menu
  for specific apps) need a Fedora package name added to `~/.config/omarchy-fedora/pkgmap`.
- Suspend is untested with NVIDIA on this setup.

## Not included on purpose

Personal wallpapers, a browser (install your own), Bangla input (OpenBangla Keyboard is built
by hand), and fonts with restricted licences (for example Nirmala UI). `google-noto-sans-bengali-fonts`
is installed for Bangla text.

## Credits

- **Omarchy**, by DHH and the Omarchy contributors, MIT: <https://github.com/basecamp/omarchy>.
  This project only adapts it to Fedora; the desktop is theirs.
- COPR maintainers: `sdegler` (Hyprland), `errornointernet` (Quickshell),
  `bieszczaders` (CachyOS kernel). RPM Fusion for the NVIDIA driver.
- [omarchy-screensaver](https://github.com/omacom/omarchy-screensaver),
  [omarchy-speedtest](https://github.com/omacom/omarchy-speedtest) and
  [folio](https://github.com/omacom/folio) from the Omarchy authors (MIT).
- [starship](https://starship.rs) and [Nerd Fonts](https://www.nerdfonts.com).
- **Claude (Anthropic)**: the port, the debugging and this installer were done with Claude.

## License

MIT, see `LICENSE`. Omarchy and the other projects above keep their own licenses.
