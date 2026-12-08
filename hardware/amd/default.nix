# hardware/amd/default.nix — Declarative AMD GPU (RADV/Mesa/VA-API) configuration for native NixOS.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

{
  boot.initrd.kernelModules = [ "amdgpu" ];

  hardware.opengl = {
    enable = true;
    driSupport = true;
    extraPackages = with pkgs; [
      mesa
      libva
    ];
  };

  environment.sessionVariables = {
    LIBVA_DRIVER_NAME = "radeonsi";
    AMD_VULKAN_ICD = "RADV";
  };
}
