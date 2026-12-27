# hosts/dgx/default.nix — Non-destructive Home Manager profile for NVIDIA DGX OS / DGX Spark (GB10 aarch64).
# Hardware verified 2026-12-09:
#   - SoC/GPU: NVIDIA GB10 Grace Blackwell (20 ARM64 cores Cortex-X925+A725, 128 GiB unified RAM, Device 2e12)
#   - Storage: Samsung MZALC4T0HBL1 3.7 TB NVMe (/dev/nvme0n1)
#   - Network: Wired enP7s7 (LAN + direct lab peer link) + MediaTek MT7925 Wi-Fi 7
# POLICY: STRICTLY preserves the NVIDIA-supported DGX OS foundation, CUDA/GB10 drivers, GNOME, APT,
# and running inference workloads until native CUDA/GB10 qualification passes.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

{
  imports = [
    ../../modules/home-manager/hanzo-desktop.nix
  ];

  home.username = lib.mkDefault "z";
  home.homeDirectory = lib.mkDefault "/home/${config.home.username}";
  home.stateVersion = lib.mkDefault "25.05";

  targets.genericLinux.enable = true;

  hanzo.desktop = {
    enable = true;
    theme = lib.mkDefault "vantablack";
    accelerator = "nvidia-cuda";
    workspaceProfile = lib.mkDefault "personal";
    enableHyprland = true;
    enableHanzodService = true;
    enableAppLaunchers = true;
    enableNativeStackEnv = true;
    # Never install conflicting kernel/driver packages; keep host NVIDIA/CUDA/GB10 intact.
    preserveHostGpuDrivers = true;
  };

  home.sessionVariables = {
    HANZO_HOST_PROFILE = "dgx";
    HANZO_ARCH = lib.mkDefault (if pkgs.stdenv.hostPlatform.isAarch64 then "aarch64" else "x86_64");
    HANZO_GPU_VENDOR = "nvidia-gb10";
  };
}
