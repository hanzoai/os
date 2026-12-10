# Hanzo OS — EVO (`x86_64`) Release Gates & Non-Destructive Migration Plan

> **Safety Notice**: Physical migration of `evo` (`10.0.0.57`) or any other lab machine (`dgx`, `van`) MUST NOT occur without explicit operator authorization after all release gates pass. Do not modify host disks, bootloaders, or production services during automated verification.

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

## 3. Cutover & Rollback (Only After Explicit Operator Authorization)

- **Target Flake**: `.#nixosConfigurations.hanzo-os` (`x86_64-linux`) or `.#nixosConfigurations.hanzo-os-headless` (if headless node role).
- **Hardware Module**: Ensure `nixosModules.hardware-amd` / `hardware-intel` / `hardware-nvidia` matches `evo` hardware before `nixos-install`.
- **Rollback**: Keep existing Ubuntu/host EFI boot entry intact during dual-boot staging so `efibootmgr` can revert to the prior OS if needed.
