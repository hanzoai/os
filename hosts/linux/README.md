# hosts/linux

Non-destructive **Hanzo OS Linux overlay** profiles for existing Linux hosts (`x86_64` and `aarch64`), aligned with **HIP-1414**.

## Profiles

- `homeConfigurations.hanzo-linux` (`x86_64-linux`): base Linux overlay (`hosts/linux/default.nix`)
- `homeConfigurations.hanzo-linux-aarch64` (`aarch64-linux`): ARM64 Linux overlay (`hosts/linux/default.nix`)
- `homeConfigurations.hanzo-linux-rocm` (`x86_64-linux`): AMD ROCm / Strix Halo (`gfx1151`) overlay (`hosts/linux/rocm.nix`)
- `homeConfigurations.hanzo-linux-cuda` (`x86_64-linux`) / `hanzo-linux-cuda-aarch64` (`aarch64-linux`): NVIDIA CUDA overlay (`hosts/linux/cuda.nix`)

## Guarantees

- Never removes GNOME, host system packages, or host NVIDIA/CUDA/ROCm drivers (`preserveHostGpuDrivers = true`).
- Wires the canonical 2026-12 native stack: `hanzo-vm` (`/dev/kvm` single-binary VMM), `hanzoai/vfs`, `hanzod`, `hanzo`, `hanzo-engine`, and `hanzo-desktop`.
- All GPU/LLM workloads are scheduled strictly via `hanzod` (zero out-of-band LLM daemons).
- Supports HIP-1414 `personal` / `business` workspace boundary profiles.
- Pair with `installers/linux/apply-host-overlay.sh` for host KVM/FD (`LimitNOFILE=2097152`), `earlyoom`/`systemd-oomd`, `sysctl`, NVMe udev, and `build.slice` hardening.
