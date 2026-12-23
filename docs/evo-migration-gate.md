# Hanzo OS — EVO (`x86_64`) Release Gates & Non-Destructive Migration Plan

> **Safety Notice**: Physical migration of `evo` ((LAN)) or any other lab machine (`dgx`, `van`) MUST NOT occur without explicit operator authorization after all release gates pass. Do not modify host disks, bootloaders, or production services during automated verification.

## 1. Release Gates (Must Pass Before Physical Cutover)

| Gate | Requirement | Verification Command / Evidence |
| :--- | :--- | :--- |
| **G1. Flake & Contracts** | `nixos-25.05` reconciled; `sandbox` (`exec`/`dev`/`desktop`/`admin`) and `nixosModules.grid` preserved | `nix flake check` |
| **G2. Graphical Desktop (QEMU `x86_64`)** | `Hyprland` + `Quickshell` boot cleanly via `greetd`, render top bar & workspaces, capture Wayland screenshot, clean `poweroff` (`exit=0`) | `tests/verify-os.sh --vm` -> `tests/artifacts/vm-results-x86_64.json`, `tests/artifacts/hanzo-desktop-x86_64.png` |
| **G3. Native `hanzod` + Fail-Closed Inference** | Native `hanzod` (`hanzoai/node` `v1.19.6`) + `hanzo-appd` (`127.0.0.1:3695`); no standby bridge substitute; HTTP `503 local_inference_unavailable` without engine; real streamed completion with local `llama-server` (`cloud_fallback: false`) | `tests/artifacts/local-inference-receipt.json`, `vm-results-x86_64.json` |
| **G4. Local Bundle Serving & Entitlements** | `POST /v1/apps/install` + SHA-256 verification + `/apps/chat/` HTTP `200`; `hanzo-desktop-open` strict local-only by default (`--remote` opt-in); missing IAM entitlement fails closed (`exit 3`) | `vm-results-x86_64.json` (`open_chat_rc: 0`, `open_agents_rc: 3`) |
| **G5. 99-App Qualification Matrix** | Honest accounting against `hanzo-inc/app#695` (`#589..#687`); no hosted URLs marked as local apps | `apps/registry/qualification-matrix.json` (`99 total`, `1 qualified_local`, `98 launcher_only_unbundled`) |
| **G6. Native Release Artifacts** | Native `x86_64` and `aarch64` ISOs built with recorded SHA-256 checksums | `installers/iso/build-iso.sh x86_64`, `installers/iso/build-iso.sh aarch64`, `tests/artifacts/iso-checksums.sha256` |

## 2. Pre-Cutover Checks on `evo` (Read-Only / Non-Destructive)

1. Confirm current `evo` state (disk layout, EFI partition, network config, running services) without mutating disk or bootloader:
   ```bash
   lsblk -f
   efibootmgr -v
   ip -br addr
   systemctl list-units --type=service --state=running
   ```
2. Back up host configuration, SSH keys, Tailscale/WireGuard state, and any local model weights to persistent off-host storage.
3. Verify the `x86_64` ISO SHA-256 checksum matches `tests/artifacts/iso-checksums.sha256`.
4. Boot the `hanzo-os-iso-x86_64` ISO in a disposable QEMU/KVM session or live USB on `evo` before touching the primary NVMe/disk.

## 3. Out-of-the-Box Native Tuning Baked Into `.#evo`

`hosts/evo/default.nix` inherits `node/mem-io-tuning.nix` and `node/host-hygiene.nix` (via `modules/common/default.nix`) plus `node/accelerators.nix` (`amd-strix-halo-rocm`), shipping all verified production optimizations out of the box:

- **Kernel memory & swap**: `vm.swappiness=10`, `vm.vfs_cache_pressure=50`, `vm.dirty_background_ratio=5`, `vm.dirty_ratio=10`, `vm.watermark_scale_factor=200`, `vm.page-cluster=0`, `transparent_hugepage=madvise` + `defrag=madvise`, `MGLRU=7` (`x86_64`), `zram` (`zstd`, priority `100`, `25%` RAM cap), `KSM=1`, and `earlyoom` protecting `hanzod`/`hanzo-vm`/`cloud-hypervisor`/`virtiofsd`/`sshd`/`gdm`/`gnome-shell` while preferring runaway compilers (`cargo`/`rustc`/`cc1`/`lld`).
- **Dual-NVMe I/O & journald**: persistent udev rule (`KERNEL=="nvme[0-9]*n[0-9]*"`, `queue/scheduler=none`, `queue/read_ahead_kb=128`), `noatime` ext4 mounts, and `journald` capped at `SystemMaxUse=200M`, `RuntimeMaxUse=64M`.
- **Minimal bare-metal hygiene ("ONLY `hanzod`")**: zero local MTA (`postfix`/`exim`/`opensmtpd`/sendmail absent, port 25 closed), zero 24/7 QEMU/libvirt (native KVM + `cloud-hypervisor` + `virtiofsd` only), `MemoryLow` protection on `hanzod` (`1G`, `OOMScoreAdjust=-500`) and `hanzo-vm.slice` (`2G`), capped `build.slice` (`CPUQuota=400%`, `MemoryHigh=8G`, `MemoryMax=12G`, `MemorySwapMax=2G`) + `hanzo-build` wrapper (`nice -n 19 ionice -c3`, `RUSTC_WRAPPER=""`), and socket-activated `hanzo-win-ondemand` opt-in.
- **AMD Strix Halo ROCm & Basic GNOME UI**: `linuxPackages_latest`, `amdgpu.gttsize=98304`, `ttm.pages_limit=25165824`, ROCm CLR/ICD + `/opt/rocm/{hip,lib}` symlinks, and opt-in basic GNOME Wayland UI (`hanzo.os.gnome.enable = true`, bloat stripped).

## 4. Cutover & Rollback (Only After Explicit Operator Authorization)

- **Target Flake**: `.#evo` (alias of `.#hanzo-os-evo`, `x86_64-linux`), which declaratively enables `hanzo.os.kube` (`/etc/hanzo/kube` + Hanzo IAM OIDC `https://hanzo.id`, zero `/etc/rancher`), `hanzo.os.hanzod`, `hanzo.os.gnome`, `hanzo.os.apps99` (all 99 cataloged Hanzo apps), `hanzo.accelerator` (`amd-strix-halo-rocm`), and `hanzo.tuning` (full mem/NVMe/build-isolation/zero-bloat baseline).
- **Safe Pre-Flight & Cutover Tool**: Run `installers/migrate-evo-hanzo-os.sh` (dry-run by default) to verify `/data` (`models`, `PG18`, `zt-data`, `local-prod`, Quasar voter keys) is on its preserved partition or verified `--backup-dir` before invoking `--execute` (`nixos-install --root /mnt --flake .#evo`).
- **Post-Boot Verification on `evo`**:
  ```bash
  sysctl vm.swappiness vm.vfs_cache_pressure vm.dirty_background_ratio vm.dirty_ratio vm.watermark_scale_factor vm.page-cluster
  cat /sys/kernel/mm/transparent_hugepage/enabled /sys/kernel/mm/transparent_hugepage/defrag /sys/kernel/mm/lru_gen/enabled /sys/kernel/mm/ksm/run
  zramctl && swapon --show
  cat /sys/block/nvme*/queue/scheduler /sys/block/nvme*/queue/read_ahead_kb
  systemctl is-active hanzod earlyoom hanzo-win-ondemand.socket
  systemctl is-active postfix libvirtd || true
  systemctl show build.slice -p CPUQuotaPerSecUSec -p MemoryHigh -p MemoryMax -p MemorySwapMax
  hanzo-build --dry-run cargo --version
  hanzo-win-ondemand status
  ```
- **Hardware Module**: `hosts/evo/default.nix` imports `hardware/amd` with Strix Halo (`gfx1151`) + MediaTek MT7925 Wi-Fi 7 kernel settings.
- **Rollback**: Keep existing Ubuntu/host EFI boot entry intact during dual-boot staging so `efibootmgr` can revert to the prior OS if needed.
