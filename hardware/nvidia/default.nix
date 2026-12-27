# hardware/nvidia/default.nix — Declarative NVIDIA GPU configuration for native Hanzo OS hosts.
# Note: On DGX OS / Linux overlay hosts, do NOT use this native kernel-driver module; use hosts/dgx instead
# which preserves the host NVIDIA/CUDA/GB10 stack untouched.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

{
  hardware.opengl = {
    enable = true;
    driSupport = true;
  };

  services.xserver.videoDrivers = [ "nvidia" ];

  hardware.nvidia = {
    modesetting.enable = true;
    open = lib.mkDefault true;
    nvidiaSettings = lib.mkDefault false;
    powerManagement.enable = lib.mkDefault false;
    package = lib.mkDefault config.boot.kernelPackages.nvidiaPackages.stable;
  };

  environment.sessionVariables = {
    LIBVA_DRIVER_NAME = "nvidia";
    GBM_BACKEND = "nvidia-drm";
    __GLX_VENDOR_LIBRARY_NAME = "nvidia";
    WLR_NO_HARDWARE_CURSORS = "1";
  };
}
