# modules/home-manager

Portable declarative **Hanzo Desktop** Home Manager module (`hanzo-desktop.nix`) for Ubuntu 24.04/26.04, NVIDIA DGX OS, Arch, and NixOS.

## Key Options

- `hanzo.desktop.theme`: `"obsidian"` | `"vantablack"` | `"light"`
- `hanzo.desktop.accelerator`: `"auto"` | `"nvidia-cuda"` | `"amd-rocm"` | `"cpu"`
- `hanzo.desktop.workspaceProfile`: `"personal"` | `"business"` (HIP-1414 workspace isolation boundary)
- `hanzo.desktop.preserveHostGpuDrivers`: strictly preserve Ubuntu/DGX host GPU drivers (`true` on Ubuntu/DGX)
- `hanzo.desktop.enableNativeStackEnv`: binds `hanzo-vm`, `hanzoai/vfs`, `hanzod` GPU scheduling, `hanzo-desktop`, and `RUSTC_WRAPPER=""`
- `hanzo.desktop.enableHanzodService`: user `hanzod.service` (`LimitNOFILE=2097152`, `ManagedOOMPreference=avoid`) + `hanzo-appd.service`
