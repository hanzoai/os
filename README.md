# Hanzo OS

[![Open in Hanzo](https://hanzo.app/badges/open-in-hanzo.svg)](https://hanzo.app/dev/open?repo=github.com/hanzoai/os&ref=main&action=open) [![Edit with Hanzo](https://hanzo.app/badges/edit-with-hanzo.svg)](https://hanzo.app/dev/open?repo=github.com/hanzoai/os&ref=main&action=edit)

**One Hanzo OS, Multiple Foundations.**

Hanzo OS is the declarative, agent-first operating system and desktop layer built on Nix, Hyprland, Quickshell, Home Manager, and `hanzod`. One unified desktop, theme system, shortcut map, and 99-app ecosystem runs identically across:

- **Native NixOS (`hanzo-os`, `hanzo-os-aarch64`, `hanzo-os-headless`, bootable ISO)** — full declarative system + desktop + Distrobox Ubuntu compatibility + `hanzo.grid` cluster module + reproducible agent sandbox images.
- **Ubuntu & NVIDIA DGX OS (`hosts/ubuntu`, `hosts/dgx`, `installers/ubuntu/`)** — non-destructive side-by-side Wayland session (`Hanzo` at GDM/SDDM login) alongside GNOME. Never removes GNOME, APT, NVIDIA/CUDA drivers, or running inference workloads.
- **macOS (`modules/darwin`, `darwinConfigurations`)** — declarative `nix-darwin` runtime, `hanzo` CLI, `hanzod`, and app ecosystem while preserving native macOS WindowServer.

## Architecture & Security Boundaries

- **Nix** distributes open-source software, desktop configurations, themes, launchers, and reproducible system/container definitions cleanly.
- **IAM + Entitlement service + `hanzod` + Cloud ingress** own paid access and licensing (aligned with the canonical 99-app catalog in `hanzo-inc/app#779`). Nix never bypasses or replaces entitlement gating.
- **Strict License Firewall:** All first-party code and packaging in this repository is dual-licensed under `MIT OR Apache-2.0` (plus standard upstream NixOS/Hyprland/Quickshell/Home Manager packages).

## Repository Layout

```text
desktop/
  hyprland/     Keyboard-first Wayland tiling WM (hyprland.conf, bindings.conf, autostart.conf)
  quickshell/   Native Qt/QML shell (Bar, Launcher, AgentOverlay, Theme) talking to hanzod
  themes/       Obsidian, Vantablack, Light theme sets + hanzo-theme switcher
  shortcuts/    Canonical shortcuts.json shared by Hyprland + Quickshell help overlay
  session/      Display-manager session entry (hanzo-desktop.desktop, hanzo-session)
modules/
  common/       Shared Nix settings, fonts, CLI tools, hanzo base
  home-manager/ Portable Hanzo Desktop module (Ubuntu, DGX, Arch, NixOS)
  nixos/        Native NixOS desktop, headless intelligence node, and bootable ISO modules
  darwin/       nix-darwin runtime/app module (preserves macOS WindowServer)
hosts/          Concrete host profiles: ubuntu, dgx, nixos, generic
hardware/       Declarative hardware modules: nvidia, amd, intel, arm64
apps/
  registry/     Canonical 99-app catalog schema, sync, generator -> .desktop + Nix packages
  packages/     Generated/declared Nix app package set
  compatibility/ Distrobox Ubuntu compatibility helper
runtime/
  hanzod/       Single local intelligence + .zip app server + MCP/ZAP + entitlement cache
  systemd/      hanzod.service and hanzo-desktop.target units
installers/     Non-destructive Ubuntu/DGX install/uninstall/rollback, NixOS install, ISO builder
node/           hanzo.grid NixOS cluster module
sandbox/        Reproducible OCI agent sandbox images (exec, dev, desktop, admin)
distroless/     Sovereign multi-arch OCI distroless base images (static, cc, base) with OpenSSL 3.5+ PQ
tests/          End-to-end validation suite + QEMU aarch64 boot verification
```

## Quick Start

### Non-Destructive Install on Ubuntu / DGX OS

```bash
./installers/ubuntu/install.sh --dry-run   # preview every action safely
./installers/ubuntu/install.sh             # installs Nix + Home Manager + Hanzo GDM session
./installers/ubuntu/rollback.sh            # roll back Home Manager generation
./installers/ubuntu/uninstall.sh           # remove Hanzo session and restore defaults
```

### Native NixOS & Bootable ISO

```bash
# Evaluate all flake outputs (x86_64-linux & aarch64-linux)
nix flake check

# Build & verify in QEMU (aarch64)
./tests/verify-os.sh --vm

# Build bootable NixOS ISO
./installers/iso/build-iso.sh x86_64   # or aarch64

# Build & verify sovereign multi-arch Distroless base images (oci.hanzo.ai/hanzoai/os:{static,cc,base})
nix build .#distroless-static .#distroless-cc .#distroless-base
./tests/distroless_test.sh
```

## License

Dual-licensed under [MIT](LICENSE-MIT) or [Apache-2.0](LICENSE-APACHE).
