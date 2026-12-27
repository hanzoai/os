# hardware/intel/default.nix — Declarative Intel GPU (Mesa/VA-API/Media Driver) for native Hanzo OS.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

{
  boot.initrd.kernelModules = [ "i915" ];

  hardware.graphics = {
    enable = lib.mkDefault true;
    extraPackages = with pkgs; [
      intel-media-driver
      vaapiIntel
      vaapiVdpau
      libvdpau-va-gl
    ];
  };

  environment.sessionVariables = {
    LIBVA_DRIVER_NAME = "iHD";
  };
}
