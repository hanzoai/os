# Hanzo OS

[![Open in Hanzo](https://hanzo.app/badges/open-in-hanzo.svg)](https://hanzo.app/dev/open?repo=github.com/hanzoai/os&ref=main&action=open) [![Edit with Hanzo](https://hanzo.app/badges/edit-with-hanzo.svg)](https://hanzo.app/dev/open?repo=github.com/hanzoai/os&ref=main&action=edit)

**[Website](https://hanzo.ai/os)** · **[Documentation](https://docs.hanzo.ai/docs/os)** · **[Hanzo Platform](https://platform.hanzo.ai)**

**One Sovereign OS, Multiple Foundations.**

Hanzo OS is the declarative, agent-first operating system and desktop layer built on Nix, Hyprland, Quickshell, Home Manager, and `hanzod`. One unified desktop, theme system, shortcut map, and 99-app ecosystem runs identically across:

- **Native Hanzo OS (`hanzo-os`, `hanzo-os-aarch64`, `hanzo-os-headless`, `evo`, `van`, bootable ISO)** — full declarative system + desktop + `hanzo-vm` (`/dev/kvm` single-binary VMM) + `hanzoai/vfs` + `hanzod` + `hanzo-engine` + `hanzo.grid` cluster module + sovereign distroless images. Zero Docker daemon requirement (HIP-1414).
- **Linux & NVIDIA DGX OS Overlay (`hosts/linux`, `hosts/dgx`, `installers/linux/`)** — non-destructive side-by-side Wayland session (`Hanzo` at GDM/SDDM login) alongside GNOME for existing Linux hosts (`x86_64` & `aarch64`, CUDA & AMD Strix Halo `gfx1151` ROCm) and NVIDIA DGX OS, plus idempotent host KVM/FD (`LimitNOFILE=2097152`), `earlyoom`/`systemd-oomd`, `sysctl`, NVMe udev, and `build.slice` hardening (`apply-host-overlay.sh`). Never removes GNOME, host system packages, NVIDIA/CUDA/ROCm drivers, or running inference workloads.
- **macOS (`modules/darwin`, `darwinConfigurations`)** — declarative `nix-darwin` runtime, `hanzo` CLI, `hanzod`, and app ecosystem while preserving native macOS WindowServer.

## Architecture & Security Boundaries (HIP-1414)

- **Nix** distributes open-source software, desktop configurations, themes, launchers, and reproducible system/container definitions cleanly.
- **Native Stack (2026-12 Canonical)**: `hanzo-vm` (`/dev/kvm` single-binary VMM), `hanzoai/vfs` (S3-backed local disks), `hanzod` (`hanzo.service` / `hanzod.service`), `hanzo` CLI, `hanzo-os` CLI, `hanzo-engine`, and `hanzo-desktop`. All GPU/LLM workloads are scheduled and supervised via `hanzod` (zero out-of-band LLM daemons).
- **IAM + Entitlement service + `hanzod` + Cloud ingress** own paid access, workspace boundaries (`personal` vs `business`), and licensing (aligned with the canonical 99-app catalog). Nix never bypasses or replaces entitlement gating.
- **Strict License Firewall:** All first-party code and packaging in this repository is dual-licensed under `MIT OR Apache-2.0` (plus standard upstream Hyprland/Quickshell/Home Manager/Nix packages).

## Pure-PQ ZAP & `.zt` Fabric

Hanzo OS enforces post-quantum transport security and dark `.zt` internal service addressing from boot through every node service and microVM:

- **Native Hanzo Root CA (`/etc/hanzo/pki/ca.crt`)**: System profiles and `modules/system/cluster-vm.nix` trust `/etc/hanzo/pki/ca.crt` natively and pre-seed control-plane PKI with FIPS 204 `ML-DSA-65` identities. Sovereign multi-arch distroless base images (`distroless/`) ship OpenSSL 3.5+ Pure-PQ (`MLKEM1024`, `ML-DSA-65`).
- **Pure-PQ mTLS 1.3 (`zap+pq://`, `MLKEM1024` + `ML-DSA-65`)**: `hanzod` cluster coordination (`HANZO_HA_ADAPTER`) is locked to Pure-PQ binary ZAP (`zap+pq://`) and forbids plaintext `zap+tcp://` fail-closed across `hanzo-os.nix`, `cluster-vm.nix`, `node/grid.nix`, and `node/native-services.nix`.
- **Local & MicroVM ZAP (`zap+unix://`, `zap+vsock://`)**: Desktop shell (`Quickshell`), `hanzod` MCP/ZAP daemons, and CI credential brokers (`zap+unix:///run/hanzo-broker/broker.sock`) communicate over host-private Unix sockets, while `hanzo-vm` guests communicate with host services over `zap+vsock://`.
- **`.zt` Internal Service Identity (`os.zt`, `hanzod.zt`, `oci.zt`)**: Container image pulls mirror `oci.hanzo.ai` directly over native Hanzo ZT (`https://oci.zt`) with zero external hairpinning, and node services resolve internal cluster peers exclusively by `.zt` identity.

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
  home-manager/ Portable Hanzo Desktop module (Linux overlay, DGX OS, native Hanzo OS)
  system/       Native Hanzo OS desktop, headless intelligence node, and bootable ISO modules
  darwin/       nix-darwin runtime/app module (preserves macOS WindowServer)
system/         Native Hanzo OS configuration entrypoint (configuration.nix)
hosts/          Concrete host profiles: linux, dgx, native, evo, van, generic
hardware/       Declarative hardware modules: nvidia, amd, intel, arm64
apps/
  registry/     Canonical 99-app catalog schema, sync, generator -> .desktop + Nix packages
  packages/     Generated/declared Nix app package set + hanzo-os CLI
  compatibility/ Distrobox generic Linux OCI container compatibility helper
runtime/
  hanzod/       Single local intelligence + .zip app server + MCP/ZAP + entitlement cache
  systemd/      hanzod.service and hanzo-desktop.target units
installers/     Non-destructive Linux/DGX overlay install/uninstall/rollback, native install, ISO builder
node/           hanzo.grid, host-hygiene, accelerators, native-services, and SI @ Home system modules & hardware profiles
sandbox/        Reproducible OCI agent sandbox images (exec, dev, desktop, admin)
distroless/     Sovereign multi-arch OCI distroless base images (static, cc, base) with OpenSSL 3.5+ PQ
tests/          End-to-end validation suite + QEMU aarch64 boot verification
```

## Quick Start

### Non-Destructive Install on Linux / DGX OS

```bash
./installers/linux/install.sh --dry-run --host-overlay  # preview user + host overlay safely
./installers/linux/install.sh --host-overlay            # Nix + Home Manager (release-25.05) + host KVM/FD/sysctl drop-ins
./installers/linux/apply-host-overlay.sh --check        # read-only production hygiene audit
./installers/linux/rollback.sh --host-overlay           # roll back Home Manager generation + host drop-ins
./installers/linux/uninstall.sh --host-overlay          # remove Hanzo session/drop-ins and restore defaults
```

**Network & download etiquette**: When syncing large model weights or artifacts over LAN/WAN, prefer bounded concurrency and `r8127` stability tuning (`--r8127-stability` on Realtek 10GbE NICs) so interactive SSH/SSE traffic stays stall-free.

### Native Hanzo OS & Bootable ISO

Use `make test` for both native CPU architectures. `make build` submits the pushed commit to Hanzo Factory for the image build. The flake checks include the package closure and the static, C++ and base image profiles on a Nix guest.

Run the graphical check inside an isolated Hanzo VM after the desktop is ready. The test needs a fresh guest with loopback only and no configured model. It verifies local chat, entitlements and the standby response, then saves a Wayland screenshot.

```console
go test -run '^TestDesktopBoot$' -count=1 -args -desktop-output /tmp/hanzo-desktop.png
```

## SI @ Home

`node/si-at-home.nix` (`nixosModules.siAtHome`) turns any supported Linux machine
into a local private AI server (`127.0.0.1:36900`) and a leaderless Hanzo Mainnet
AI Coin node (`hanzod` supervising `hanzo-engine`).

```nix
hanzo.siAtHome = {
  enable = true;
  profile = "auto";
  modelTier = "auto";
  walletAddressFile = "/var/lib/hanzo/wallet-address";
  workClasses = [ "inference" "rlvr-rollout" "blind-eval" ];
  onlyWhenOnAC = false;
  pauseOnGameProcess = true;
  powerLimitWatts = 140; # optional quiet living-room cap
};
```

Key design invariants:

- **Outbound-only networking**: Mainnet traffic connects outbound to `mainnetUrl`
  (default `https://api.hanzo.ai`). Zero inbound ports are opened in the firewall
  and no UPnP or router port-forwarding is required.
- **No secrets in `/nix/store`**: `walletAddressFile` is delivered to the
  unprivileged `hanzo` user at runtime via systemd `LoadCredential` and asserted
  never to point inside `/nix/store`.
- **Zero env-var tuning spaghetti**: hardware detection and kernel selection live
  in `hanzo-engine`'s built-in `AutoHardwareProfile`, not hand-maintained shell
  environment flags.
- **Clean lifecycle**: `SIGTERM` stops `hanzod` and tears down `hanzo-engine`
  cleanly so VRAM is released; on handhelds, `onlyWhenOnAC` pairs systemd
  `ConditionACPower` with `udev` mains triggers for zero-polling unplug shutdown.

### Hardware Profiles

| module | configuration | hardware | defaults |
|---|---|---|---|
| `nixosModules.bc250` | `nixosConfigurations.hanzo-bc250` | AMD BC-250 (harvested PS5 Oberon RDNA 2 APU, 16 GB unified GDDR6 @ 448 GB/s) | Mesa RADV Vulkan, `amdgpu.sg_display=0`, zram/swap off for unified memory, `zen7-mini` |
| `nixosModules.rogAllyX` | `nixosConfigurations.hanzo-rog-ally-x` | ASUS ROG Xbox Ally X (Ryzen Z2 Extreme RDNA 3.5, 24 GB LPDDR5x) | UEFI dual-boot GRUB (`useOSProber = true`), Mesa RADV Vulkan, `onlyWhenOnAC = true`, `zen7-mini` |
| `nixosModules.gamingPc` | `nixosConfigurations.hanzo-gaming-pc` | Generic x86_64 dual-boot Gaming PC (Vulkan / ROCm / CUDA) | UEFI dual-boot GRUB (`useOSProber = true`), `pauseOnGameProcess = true`, `modelTier = "auto"` |

### Console & Hardware Honesty Note

- **Retail PS5**: Sony's retail PlayStation 5 ships with a cryptographically
  locked bootloader and hypervisor. It cannot boot bare-metal Linux / Hanzo OS
  without exploits, which Hanzo OS does not rely on or ship.
- **AMD BC-250**: Harvested PS5 Oberon APU compute boards expose standard UEFI
  firmware and boot bare-metal Hanzo OS (`hanzo-bc250`) cleanly over Mesa RADV
  Vulkan.
- **Xbox Series X|S**: Retail Xbox consoles do not boot bare-metal Linux; they
  run SI @ Home via Microsoft's **Official Developer Mode** as a native DX12 /
  `wgpu` app outside this Hanzo OS flake.
- **ROG Xbox Ally X & x86_64 Gaming PCs**: Standard UEFI x86_64 machines that
  dual-boot **Windows Gaming ↔ Hanzo OS** via GRUB `os-prober`.

### Build & Boot SI @ Home

```bash
# Inspect flake outputs
nix flake show github:hanzoai/os

# Provision the runtime wallet address outside /nix/store
sudo install -d -m 0750 /var/lib/hanzo
printf '%s\n' '<your-wallet-address>' | sudo install -m 0400 /dev/stdin /var/lib/hanzo/wallet-address

# Switch directly to a hardware profile
hanzo-os switch github:hanzoai/os#hanzo-bc250
# or: #hanzo-rog-ally-x | #hanzo-gaming-pc
```

Or compose a hardware profile module into your host's own `flake.nix` alongside
its generated `hardware-configuration.nix`:

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.05";
    hanzo-os.url = "github:hanzoai/os";
  };

  outputs = { nixpkgs, hanzo-os, ... }: {
    nixosConfigurations.living-room = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        ./hardware-configuration.nix
        hanzo-os.nixosModules.bc250
        {
          hanzo.siAtHome = {
            walletAddressFile = "/var/lib/hanzo/wallet-address";
            powerLimitWatts = 140;
          };
        }
      ];
    };
  };
}
```

## Documentation & Platform

- **Product**: [hanzo.ai/os](https://hanzo.ai/os)
- **Docs**: [docs.hanzo.ai/docs/os](https://docs.hanzo.ai/docs/os)
- **Console**: [platform.hanzo.ai](https://platform.hanzo.ai)

## License

Dual-licensed under [MIT](LICENSE-MIT) or [Apache-2.0](LICENSE-APACHE).

---

Hanzo AI, Inc. · San Francisco, CA · https://hanzo.ai
