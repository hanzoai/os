# hosts/linux/rocm.nix — Non-destructive Hanzo OS Linux overlay for AMD ROCm / Strix Halo (gfx1151 x86_64).
# Preserves host amdgpu/ROCm drivers, GNOME, and system packages while wiring hanzod + hanzo-desktop cleanly for ROCm.
# License: MIT OR Apache-2.0
{ lib, ... }:

{
  imports = [
    ./default.nix
  ];

  hanzo.desktop = {
    accelerator = "amd-rocm";
    rocmGfxOverride = lib.mkDefault "11.5.1";
    preserveHostGpuDrivers = true;
  };

  home.sessionVariables = {
    HANZO_HOST_PROFILE = "linux-rocm";
    HANZO_GPU_VENDOR = "amd-strix-halo-rocm";
  };
}
