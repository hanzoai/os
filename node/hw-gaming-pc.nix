# Generic x86_64 dual-boot Gaming PC hardware profile.
#
# Auto-tuned across Vulkan, ROCm, and CUDA by hanzo-engine's built-in
# AutoHardwareProfile. Yields GPU VRAM immediately when gaming workloads start
# and boots alongside Windows via GRUB os-prober.
{
  lib,
  pkgs,
  ...
}:

{
  imports = [ ./si-at-home.nix ];

  # Dual-boot UEFI alongside Windows via GRUB os-prober.
  boot.loader = {
    efi.canTouchEfiVariables = lib.mkDefault true;
    grub = {
      enable = lib.mkDefault true;
      efiSupport = lib.mkDefault true;
      device = lib.mkDefault "nodev";
      useOSProber = lib.mkDefault true;
    };
  };

  hardware.enableRedistributableFirmware = lib.mkDefault true;

  # Open-source Vulkan (Mesa RADV for AMD, ANV for Intel) works out of the box.
  # Hosts with NVIDIA GPUs can enable proprietary/open drivers in their own
  # configuration.nix (`services.xserver.videoDrivers = [ "nvidia" ];`) without
  # forcing unfree packages into the base flake evaluation.
  hardware.graphics = {
    enable = true;
    enable32Bit = lib.mkDefault true;
  };

  networking.networkmanager.enable = lib.mkDefault true;

  environment.systemPackages = [
    pkgs.vulkan-tools
  ];

  hanzo.siAtHome = {
    enable = lib.mkDefault true;
    profile = lib.mkDefault "gaming-pc";
    modelTier = lib.mkDefault "auto";
    onlyWhenOnAC = lib.mkDefault false;
    pauseOnGameProcess = lib.mkDefault true;
  };
}
