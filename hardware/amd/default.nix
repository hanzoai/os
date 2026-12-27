# hardware/amd/default.nix — Declarative AMD GPU (RADV/Mesa/VA-API) configuration for native Hanzo OS.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

{
  boot.initrd.kernelModules = [ "amdgpu" ];

  hardware.graphics = {
    enable = lib.mkDefault true;
    extraPackages = with pkgs; [
      mesa
      libva
    ];
  };

  environment.sessionVariables = {
    LIBVA_DRIVER_NAME = lib.mkDefault "radeonsi";
    AMD_VULKAN_ICD = lib.mkDefault "RADV";
  };
}
