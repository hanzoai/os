# hosts/ubuntu/rocm.nix — Non-destructive NixOS-on-Ubuntu overlay for AMD ROCm / Strix Halo (gfx1151 x86_64).
# Preserves Ubuntu host amdgpu/ROCm drivers, GNOME, and APT while wiring hanzod + hanzo-desktop cleanly for ROCm.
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
    HANZO_HOST_PROFILE = "ubuntu-rocm";
    HANZO_GPU_VENDOR = "amd-strix-halo-rocm";
  };
}
