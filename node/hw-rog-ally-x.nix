# ASUS ROG Xbox Ally X hardware profile.
#
# Ryzen Z2 Extreme (RDNA 3.5) with 24 GB unified LPDDR5x. Configured for clean
# UEFI dual-boot (Windows Gaming <-> Hanzo OS via GRUB os-prober), Mesa RADV
# Vulkan, and AC-only SI @ Home operation so battery life is never touched.
{
  lib,
  pkgs,
  ...
}:

{
  imports = [ ./si-at-home.nix ];

  # Dual-boot UEFI: GRUB with os-prober discovers Windows Boot Manager on the
  # shared EFI System Partition automatically.
  boot.loader = {
    efi.canTouchEfiVariables = lib.mkDefault true;
    grub = {
      enable = lib.mkDefault true;
      efiSupport = lib.mkDefault true;
      device = lib.mkDefault "nodev";
      useOSProber = lib.mkDefault true;
    };
  };

  # RDNA 3.5 (Ryzen Z2 Extreme) amdgpu, Wi-Fi, and handheld embedded-controller
  # support lands fastest on the latest mainline kernel.
  boot.kernelPackages = lib.mkDefault pkgs.linuxPackages_latest;
  boot.initrd.kernelModules = [ "amdgpu" ];

  hardware.enableRedistributableFirmware = lib.mkDefault true;
  hardware.cpu.amd.updateMicrocode = lib.mkDefault true;

  # Mesa RADV Vulkan for RDNA 3.5; 32-bit enabled for handheld Linux gaming.
  hardware.graphics = {
    enable = true;
    enable32Bit = lib.mkDefault true;
  };

  networking.networkmanager.enable = lib.mkDefault true;
  services.power-profiles-daemon.enable = lib.mkDefault true;
  services.upower.enable = lib.mkDefault true;

  environment.systemPackages = [
    pkgs.vulkan-tools
  ];

  hanzo.siAtHome = {
    enable = lib.mkDefault true;
    profile = lib.mkDefault "rog-ally-x";
    modelTier = lib.mkDefault "zen7-mini";
    onlyWhenOnAC = lib.mkDefault true;
    pauseOnGameProcess = lib.mkDefault true;
  };
}
