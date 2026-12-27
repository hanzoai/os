# hosts/linux/cuda.nix — Non-destructive Hanzo OS Linux overlay for NVIDIA CUDA (Blackwell/Hopper/Ada).
# Preserves host NVIDIA/CUDA drivers, GNOME, and system packages while wiring hanzod + hanzo-desktop cleanly for CUDA.
# License: MIT OR Apache-2.0
{ lib, ... }:

{
  imports = [
    ./default.nix
  ];

  hanzo.desktop = {
    accelerator = "nvidia-cuda";
    preserveHostGpuDrivers = true;
  };

  home.sessionVariables = {
    HANZO_HOST_PROFILE = "linux-cuda";
    HANZO_GPU_VENDOR = "nvidia-cuda";
  };
}
