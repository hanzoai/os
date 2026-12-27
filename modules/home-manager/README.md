# modules/home-manager

Portable declarative **Hanzo Desktop** Home Manager module (`hanzo-desktop.nix`) for Linux overlay hosts, NVIDIA DGX OS, and native Hanzo OS.

## Key Options

- `hanzo.desktop.theme`: `"obsidian"` | `"vantablack"` | `"light"`
- `hanzo.desktop.accelerator`: `"auto"` | `"nvidia-cuda"` | `"amd-rocm"` | `"cpu"`
- `hanzo.desktop.workspaceProfile`: `"personal"` | `"business"` (HIP-1414 workspace isolation boundary)
- `hanzo.desktop.preserveHostGpuDrivers`: strictly preserve Linux/DGX host GPU drivers (`true` on Linux overlay / DGX)
- `hanzo.desktop.enableNativeStackEnv`: binds `hanzo-vm`, `hanzoai/vfs`, `hanzod` GPU scheduling, `hanzo-desktop`, and `RUSTC_WRAPPER=""`
- `hanzo.desktop.enableHanzodService`: user `hanzod.service` (`LimitNOFILE=2097152`, `ManagedOOMPreference=avoid`) + `hanzo-appd.service`
