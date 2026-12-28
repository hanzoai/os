# hosts/van/default.nix — Native Hanzo OS headless hardware profile for VAN (Compute & Quasar Witness).
# Hardware verified 2026-12-09:
#   - CPU: Dual Intel Xeon E5-2680 v4 @ 2.40 GHz (56 threads, 64 GiB ECC RAM)
#   - GPU: Matrox G200eR2 (headless server BMC framebuffer)
#   - Storage: Crucial MX500 1TB SATA (/dev/sda)
#   - Network: LAN
#   - Role: Headless hanzo-k8s server + Quasar 5/5 consensus witness + Hanzo Cloud peer (:8010)
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

{
  imports = [
    ../../modules/system/headless.nix
  ];

  networking.hostName = "van";
  system.stateVersion = lib.mkDefault "25.05";

  boot.initrd.availableKernelModules = [
    "ahci"
    "ehci_pci"
    "xhci_pci"
    "megaraid_sas"
    "usbhid"
    "sd_mod"
  ];
  boot.kernelModules = [ "kvm-intel" "mgag200" ];

  boot.loader = {
    grub = {
      enable = lib.mkDefault true;
      device = lib.mkDefault "/dev/disk/by-id/ata-CT1000MX500SSD1";
    };
  };

  hardware.cpu.intel.updateMicrocode = lib.mkDefault true;
  hardware.enableRedistributableFirmware = lib.mkDefault true;

  fileSystems."/" = lib.mkDefault {
    device = "/dev/disk/by-label/hanzo-van-root";
    fsType = "ext4";
  };

  environment.etc."hanzo/registries.yaml" = {
    text = ''
      # Managed declaratively by Hanzo OS (hosts/van).
      mirrors:
        "oci.hanzo.ai":
          endpoint:
            - "https://oci.zt"
    '';
    mode = "0644";
  };

  systemd.tmpfiles.rules = [
    "d /etc/hanzo 0755 root root -"
    "d /var/lib/hanzo/k8s 0750 root root -"
    "d /run/hanzo-vm 0755 root root -"
  ];

  environment.sessionVariables = {
    HANZO_HOST_PROFILE = "van";
    HANZO_HA_ROLE = "witness";
    HANZO_CONFIG_DIR = "/etc/hanzo";
    HANZO_DATA_DIR = "/var/lib/hanzo/k8s";
    HANZO_VM_ZAP_ENDPOINT = "zap+unix:///run/hanzo-vm/zap.sock";
    HANZO_QUASAR_QUORUM = "5/5";
    HANZO_QUASAR_ZAP_ENDPOINT = "zap+pq://127.0.0.1:9182";
    KUBECONFIG = "/etc/hanzo/kubeconfig.yaml";
  };

  # Headless server profile: GNOME UI strictly disabled; inherits out-of-box mem/io/build.slice tuning
  services.xserver.enable = lib.mkForce false;
  services.xserver.desktopManager.gnome.enable = lib.mkForce false;
  hanzo.tuning = {
    enable = true;
    winOndemand.enable = lib.mkDefault false;
  };

  # Declarative k3s CPU guardrail alongside hanzod 200%/2G/5s guardrails in headless.nix
  systemd.services.k3s.serviceConfig = {
    CPUQuota = lib.mkDefault "400%";
    TimeoutStopSec = lib.mkDefault 15;
  };

  services.openssh = {
    enable = true;
    settings.PasswordAuthentication = lib.mkDefault false;
  };

  networking.firewall = {
    enable = lib.mkDefault true;
    allowedTCPPorts = [
      22    # SSH
      2380  # Quasar consensus ZAP transport
      2381  # Kine metrics/health
      3690  # hanzod
      5433  # PG18 witness/standby
      5435  # hanzo-ha-proxy
      6443  # hanzo-k8s Kubernetes API
      8010  # Hanzo Cloud peer (port 8000 reserved for graph-node-lux)
      9182  # Pure-PQ Quasar ZAP
      9653  # Hanzo Cloud ZAP
      10250 # kubelet
    ];
  };
}
