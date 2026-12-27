# hosts/evo/default.nix — Native Hanzo OS hardware profile for EVO (first physical rollout candidate).
# Hardware profile (AMD Strix Halo x86_64):
#   - CPU/APU: AMD Ryzen AI MAX+ 395 w/ Radeon 8060S (Strix Halo, gfx1151, 32 threads, 122 GiB usable / 128 GiB unified RAM)
#   - GPU/Compute: amdgpu + ROCm (gfx1151) + Mesa RADV Vulkan
#   - Storage: Dual NVMe (primary root/EFI + secondary/preserved /data NVMe; persistent udev scheduler=none, read_ahead_kb=128)
#   - UI: Basic GNOME Wayland UI opt-in (GDM + minimal GNOME Shell) + Hanzo Hyprland session option
#   - Virtualization: Zero 24/7 QEMU/libvirt; native KVM + cloud-hypervisor + virtiofsd + socket-activated hanzo-win-ondemand opt-in
#   - Role: First native Hanzo OS physical rollout (Quasar voter + hanzo-kube server + local AI + 99 apps)
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

let
  rocmExtraPackages =
    lib.optionals (pkgs ? rocmPackages && pkgs.rocmPackages ? clr) [
      pkgs.rocmPackages.clr
      pkgs.rocmPackages.clr.icd
    ];
  rocmTools =
    lib.optionals (pkgs ? rocmPackages && pkgs.rocmPackages ? rocminfo) [ pkgs.rocmPackages.rocminfo ]
    ++ lib.optionals (pkgs ? rocmPackages && pkgs.rocmPackages ? rocm-smi) [ pkgs.rocmPackages.rocm-smi ];
in
{
  imports = [
    ../../modules/system/hanzo-os.nix
    ../../hardware/amd
    ../../node/accelerators.nix
  ];

  networking.hostName = "evo";
  system.stateVersion = lib.mkDefault "25.05";

  # Modern Linux kernel required for AMD Strix Halo (gfx1151) + MediaTek MT7925 Wi-Fi 7 + MGLRU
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
    # Allow large unified-memory VRAM allocations on 122 GiB usable / 128 GiB Strix Halo APU for local inference
    "amdgpu.gttsize=98304"
    "ttm.pages_limit=25165824"
  ];

  boot.loader = {
    systemd-boot.enable = lib.mkDefault true;
    efi.canTouchEfiVariables = lib.mkDefault true;
  };

  hardware.cpu.amd.updateMicrocode = lib.mkDefault true;
  hardware.enableRedistributableFirmware = lib.mkDefault true;

  # ROCm / HIP userspace runtime alongside Mesa RADV/VA-API
  hardware.graphics.extraPackages = rocmExtraPackages;

  environment.systemPackages = rocmTools ++ (with pkgs; [
    nvme-cli
    vulkan-tools
    lm_sensors
  ]);

  # Declarative label-based dual-NVMe filesystems preserving /data (models, PG18, zt-data, local-prod, Quasar voter keys)
  fileSystems."/" = lib.mkDefault {
    device = "/dev/disk/by-label/hanzo-evo-root";
    fsType = "ext4";
    options = [ "noatime" ];
  };
  fileSystems."/boot" = lib.mkDefault {
    device = "/dev/disk/by-label/HANZO-EFI";
    fsType = "vfat";
  };
  fileSystems."/data" = lib.mkDefault {
    device = "/dev/disk/by-label/hanzo-evo-data";
    fsType = "ext4";
    options = [ "noatime" "nofail" "x-systemd.device-timeout=5s" ];
  };

  # Ensure canonical /etc/hanzo, preserved /data, and ROCm /opt/rocm/hip symlink exist
  systemd.tmpfiles.rules = [
    "d /etc/hanzo 0755 root root -"
    "d /data 0755 root root -"
    "d /data/vms/windows-build 0755 root root -"
    "d /opt/rocm 0755 root root -"
  ] ++ lib.optionals (pkgs ? rocmPackages && pkgs.rocmPackages ? clr) [
    "L+ /opt/rocm/hip - - - - ${pkgs.rocmPackages.clr}"
    "L+ /opt/rocm/lib - - - - ${pkgs.rocmPackages.clr}/lib"
  ];

  # Declarative AMD Strix Halo ROCm accelerator profile
  hanzo.accelerator = {
    enable = true;
    profile = "amd-strix-halo-rocm";
    rocmGfxOverride = "11.5.1";
  };

  # Verified production bare-metal memory, dual-NVMe I/O, build-isolation, and zero-bloat tuning
  hanzo.tuning = {
    enable = true;
    memory = {
      swappiness = lib.mkDefault 10;
      vfsCachePressure = lib.mkDefault 50;
      dirtyBackgroundRatio = lib.mkDefault 5;
      dirtyRatio = lib.mkDefault 10;
      watermarkScaleFactor = lib.mkDefault 200;
      pageCluster = lib.mkDefault 0;
      transparentHugepage = lib.mkDefault "madvise";
      mglruMask = lib.mkDefault 7;
    };
    compressedSwap = {
      mode = lib.mkDefault "zram";
      memoryPercent = lib.mkDefault 25;
      priority = lib.mkDefault 100;
    };
    # Deduplicate container / on-demand microVM pages on 122 GiB unified RAM
    ksm.enable = lib.mkDefault true;
    nvme = {
      enable = true;
      readAheadKb = lib.mkDefault 128;
    };
    earlyoom.enable = true;
    bareMetalHygiene = {
      forbidMta = true;
      forbidAlwaysOnLibvirt = true;
    };
    vmRuntime = {
      enable = true;
      memoryLow = lib.mkDefault "2G";
    };
    buildIsolation = {
      enable = true;
      cpuQuota = lib.mkDefault "400%";
      memoryHigh = lib.mkDefault "8G";
      memoryMax = lib.mkDefault "12G";
      memorySwapMax = lib.mkDefault "2G";
    };
    # Socket-activated on-demand Windows build VM helper (zero 24/7 QEMU/libvirt)
    winOndemand.enable = lib.mkDefault true;
  };

  # Canonical /etc/hanzo paths + ROCm / HIP & Vulkan compute environment for Radeon 8060S (gfx1151)
  environment.sessionVariables = {
    HANZO_HOST_PROFILE = "evo";
    HANZO_CONFIG_DIR = "/etc/hanzo";
    HANZO_DATA_DIR = "/data";
    KUBECONFIG = "/etc/hanzo/kube/kubeconfig.yaml";
    HSA_OVERRIDE_GFX_VERSION = lib.mkDefault "11.5.1";
    AMD_VULKAN_ICD = lib.mkDefault "RADV";
    LIBVA_DRIVER_NAME = lib.mkDefault "radeonsi";
  };

  hanzo.os = {
    enable = true;
    enableDesktop = lib.mkDefault true;
    # Opt-in basic GNOME Wayland UI on workstation/GPU host evo (zero GNOME bloat)
    gnome.enable = lib.mkDefault true;
    linuxCompat.enable = lib.mkDefault true;
    apps99.enable = true;
    hanzod = {
      enable = true;
      cpuQuota = "200%";
      memoryLow = "1G";
      memoryMax = "4G";
      oomScoreAdjust = -500;
      timeoutStopSec = 5;
    };
    kube = {
      enable = true;
      role = "server";
      configDir = "/etc/hanzo/kube";
      dataDir = "/var/lib/hanzo/kube";
      iamIssuer = "https://hanzo.id";
      iamClientId = "hanzo-kube";
      cpuQuota = "400%";
    };
  };

  # Preserve SSH + Quasar/Kine/hanzo-kube lab ports on LAN & direct peer link (port 25 strictly closed)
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
      6443  # hanzo-kube Kubernetes API
      8000  # Hanzo Cloud production
      8002  # Hanzo Cloud testnet
      9653  # Hanzo Cloud ZAP
      10250 # kubelet
    ];
  };
}
