# hosts/evo/default.nix — Native Hanzo OS hardware profile for EVO (first physical reference machine).
# Hardware verified 2026-12-09:
#   - CPU/APU: AMD Ryzen AI MAX+ 395 w/ Radeon 8060S (Strix Halo, gfx1151, 32 threads, 128 GiB unified RAM)
#   - Storage: Lexar NQ790 2TB NVMe (/dev/nvme0n1)
#   - Network: Wired eno1 (LAN 10.0.0.57 + direct lab peer link 192.168.77.1) + MediaTek MT7925 Wi-Fi 7
#   - Role: First native Hanzo OS physical migration candidate (Quasar voter + k3s server + Cloud + local AI)
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

{
  imports = [
    ../../modules/nixos/hanzo-os.nix
    ../../hardware/amd
  ];

  networking.hostName = "evo";
  system.stateVersion = lib.mkDefault "25.05";

  # Modern Linux kernel required for AMD Strix Halo (gfx1151) + MediaTek MT7925 Wi-Fi 7
  boot.kernelPackages = lib.mkDefault pkgs.linuxPackages_latest;
  boot.initrd.availableKernelModules = [
    "nvme"
    "xhci_pci"
    "thunderbolt"
    "usbhid"
    "usb_storage"
    "sd_mod"
  ];
  boot.kernelModules = [ "kvm-amd" "amdgpu" "mt7925e" ];
  boot.kernelParams = [
    # Allow large unified-memory VRAM allocations on 128 GiB Strix Halo APU for local inference
    "amdgpu.gttsize=98304"
    "ttm.pages_limit=25165824"
  ];

  boot.loader = {
    systemd-boot.enable = lib.mkDefault true;
    efi.canTouchEfiVariables = lib.mkDefault true;
  };

  hardware.cpu.amd.updateMicrocode = lib.mkDefault true;
  hardware.enableRedistributableFirmware = lib.mkDefault true;

  # Declarative label-based filesystems so physical installation preserves /data (models, PG18, local-prod)
  fileSystems."/" = lib.mkDefault {
    device = "/dev/disk/by-label/hanzo-evo-root";
    fsType = "ext4";
  };
  fileSystems."/boot" = lib.mkDefault {
    device = "/dev/disk/by-label/HANZO-EFI";
    fsType = "vfat";
  };

  # ROCm / HIP & Vulkan compute environment for Radeon 8060S (gfx1151)
  environment.sessionVariables = {
    HANZO_HOST_PROFILE = "evo";
    HSA_OVERRIDE_GFX_VERSION = "11.5.1";
    AMD_VULKAN_ICD = "RADV";
    LIBVA_DRIVER_NAME = "radeonsi";
  };

  hanzo.os = {
    enable = true;
    enableDesktop = lib.mkDefault true;
    ubuntuCompat.enable = lib.mkDefault true;
    hanzod = {
      enable = true;
      cpuQuota = "200%";
      memoryMax = "2G";
      timeoutStopSec = 5;
    };
    k3sGuard = {
      enable = true;
      cpuQuota = "400%";
    };
  };

  # Preserve SSH + Quasar/Kine/k3s lab ports on LAN & direct peer link
  services.openssh = {
    enable = true;
    settings.PasswordAuthentication = lib.mkDefault false;
  };

  networking.firewall = {
    enable = lib.mkDefault true;
    allowedTCPPorts = [
      22    # SSH
      2379  # Kine/etcd client API
      2380  # Quasar consensus ZAP transport
      2381  # Kine metrics/health
      3690  # hanzod
      5432  # PG18 local/replication
      5435  # hanzo-ha-proxy
      6443  # k3s Kubernetes API
      8000  # Hanzo Cloud production
      8002  # Hanzo Cloud testnet
      9653  # Hanzo Cloud ZAP
      10250 # kubelet
    ];
  };
}
