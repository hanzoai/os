# AMD BC-250 hardware profile (harvested PS5 Oberon RDNA 2 APU).
#
# 16 GB unified GDDR6 @ 448 GB/s with standard UEFI firmware, unlike a retail
# PS5's locked bootloader. Runs bare-metal Hanzo OS over Mesa RADV Vulkan with
# zero swap/zram so AutoHardwareProfile sees the full unified memory pool.
{
  lib,
  pkgs,
  ...
}:

{
  imports = [ ./si-at-home.nix ];

  boot.loader = {
    systemd-boot.enable = lib.mkDefault true;
    efi.canTouchEfiVariables = lib.mkDefault true;
  };

  boot.initrd.kernelModules = [ "amdgpu" ];
  boot.kernelModules = [ "amdgpu" ];

  # amdgpu.sg_display=0 is load-bearing on the Oberon/Cyan Skillfish APU:
  # scatter-gather display hangs or corrupts scanout on the BC-250 board.
  boot.kernelParams = [
    "amdgpu.sg_display=0"
    "amdgpu.gpu_recovery=1"
  ];

  # Linux firmware blobs for Cyan Skillfish / Oberon amdgpu microcode.
  hardware.enableRedistributableFirmware = lib.mkDefault true;
  hardware.cpu.amd.updateMicrocode = lib.mkDefault true;

  # Mesa RADV is the default AMD Vulkan ICD when hardware.graphics is enabled
  # and AMDVLK is not installed.
  hardware.graphics.enable = true;

  # Unified 16 GB GDDR6: zram steals RAM for compressed swap and disk swap
  # thrashes unified GTT allocations under inference load. Leave both off so
  # AutoHardwareProfile budgets the real 16 GB pool cleanly.
  zramSwap.enable = lib.mkDefault false;
  swapDevices = lib.mkDefault [ ];
  boot.kernel.sysctl."vm.swappiness" = lib.mkDefault 0;

  environment.systemPackages = [
    pkgs.vulkan-tools
    pkgs.lm_sensors
  ];

  hanzo.siAtHome = {
    enable = lib.mkDefault true;
    profile = lib.mkDefault "bc250";
    modelTier = lib.mkDefault "zen7-mini";
    onlyWhenOnAC = lib.mkDefault false;
    pauseOnGameProcess = lib.mkDefault false;
  };
}
