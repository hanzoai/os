# hosts/dgx/default.nix — Non-destructive Home Manager profile for NVIDIA DGX OS / DGX Spark (GB10 aarch64).
# STRICTLY preserves host NVIDIA/CUDA/GB10 drivers, GNOME, APT, and running inference workloads.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

{
  imports = [
    ../../modules/home-manager/hanzo-desktop.nix
  ];

  home.username = lib.mkDefault "z";
  home.homeDirectory = lib.mkDefault "/home/${config.home.username}";
  home.stateVersion = lib.mkDefault "24.05";

  targets.genericLinux.enable = true;

  hanzo.desktop = {
    enable = true;
    theme = lib.mkDefault "vantablack";
    enableHyprland = true;
    enableHanzodService = true;
    enableAppLaunchers = true;
    # Never install conflicting kernel/driver packages; keep host NVIDIA/CUDA/GB10 intact.
    preserveHostGpuDrivers = true;
  };

  home.sessionVariables = {
    HANZO_HOST_PROFILE = "dgx";
    LIBVA_DRIVER_NAME = "nvidia";
    GBM_BACKEND = "nvidia-drm";
    __GLX_VENDOR_LIBRARY_NAME = "nvidia";
    WLR_NO_HARDWARE_CURSORS = "1";
  };
}
