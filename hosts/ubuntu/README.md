# hosts/ubuntu

Non-destructive **NixOS-on-Ubuntu overlay** profiles for Ubuntu 24.04/26.04 (`x86_64` and `aarch64`), aligned with **HIP-1414**.

## Profiles

- `homeConfigurations.hanzo-ubuntu` (`x86_64-linux`): base Ubuntu overlay (`hosts/ubuntu/default.nix`)
- `homeConfigurations.hanzo-ubuntu-aarch64` (`aarch64-linux`): ARM64 Ubuntu overlay (`hosts/ubuntu/default.nix`)
- `homeConfigurations.hanzo-ubuntu-rocm` (`x86_64-linux`): AMD ROCm / Strix Halo (`gfx1151`) overlay (`hosts/ubuntu/rocm.nix`)
- `homeConfigurations.hanzo-ubuntu-cuda` (`x86_64-linux`) / `hanzo-ubuntu-cuda-aarch64` (`aarch64-linux`): NVIDIA CUDA overlay (`hosts/ubuntu/cuda.nix`)

## Guarantees

- Never removes GNOME, APT packages, or host NVIDIA/CUDA/ROCm drivers (`preserveHostGpuDrivers = true`).
- Wires the canonical 2026-12 native stack: `hanzo-vm` (`/dev/kvm` single-binary VMM), `hanzoai/vfs`, `hanzod`, `hanzo`, `hanzo-engine`, and `hanzo-desktop`.
- All GPU/LLM workloads are scheduled strictly via `hanzod` (zero out-of-band LLM daemons).
- Supports HIP-1414 `personal` / `business` workspace boundary profiles.
- Pair with `installers/ubuntu/apply-host-overlay.sh` for host KVM/FD (`LimitNOFILE=2097152`), `earlyoom`/`systemd-oomd`, `sysctl`, NVMe udev, and `build.slice` hardening.
