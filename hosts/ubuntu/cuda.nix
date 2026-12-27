# hosts/ubuntu/cuda.nix — Non-destructive NixOS-on-Ubuntu overlay for NVIDIA CUDA (Blackwell/Hopper/Ada).
# Preserves Ubuntu host NVIDIA/CUDA drivers, GNOME, and APT while wiring hanzod + hanzo-desktop cleanly for CUDA.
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
    HANZO_HOST_PROFILE = "ubuntu-cuda";
    HANZO_GPU_VENDOR = "nvidia-cuda";
  };
}
