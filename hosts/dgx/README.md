# hosts/dgx

Non-destructive **Hanzo OS Linux / NVIDIA DGX OS** overlay profile for NVIDIA DGX Spark (GB10 Grace Blackwell `aarch64`) and `x86_64` DGX hosts.

## Profiles

- `homeConfigurations.hanzo-dgx` (`aarch64-linux`)
- `homeConfigurations.hanzo-dgx-x86_64` (`x86_64-linux`)

## Guarantees

- Strictly preserves NVIDIA DGX OS, CUDA/GB10 drivers, GNOME, system packages, and running workloads (`preserveHostGpuDrivers = true`, `accelerator = "nvidia-cuda"`).
- Routes all GPU/LLM workloads through `hanzod` (`HANZO_GPU_SCHEDULER=hanzod`) and native KVM workloads through `hanzo-vm` + `hanzoai/vfs`.
- Pair with `installers/linux/apply-host-overlay.sh --arch aarch64` for `LimitNOFILE=2097152`, `MGLRU=3`, `earlyoom`/`systemd-oomd`, and `sysctl` SSE keepalive hardening.
