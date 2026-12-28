# modules/system/cluster-vm.nix — Native Hanzo OS (declarative NixOS) cluster-node VM guest image.
# Replaces Debian guest rootfs images inside hanzo-vm on Ubuntu/Linux hosts (dgx aarch64, evo/van x86_64).
# Wires canonical /etc/hanzo & /var/lib/hanzo paths, local oci.hanzo.ai mirror (zero Cloudflare hairpin),
# native hanzo-vm ZAP runtime (zap+unix:///run/hanzo-vm/zap.sock), hanzod (Quasar 5/5 consensus),
# and de-Ranchered Hanzo Kubernetes (hanzoai/k3s).
# License: MIT OR Apache-2.0
{ config, lib, pkgs, modulesPath, ... }:

let
  cfg = config.hanzo.clusterVm;
  hanzoPkgs = import ../../apps/packages { inherit pkgs; };
  isAarch64 = pkgs.stdenv.hostPlatform.isAarch64;
  consoleDev = if isAarch64 then "ttyAMA0" else "ttyS0";

  registriesYaml = ''
    # Managed declaratively by Hanzo OS (hanzo.clusterVm).
    # Mirrors oci.hanzo.ai directly over native Hanzo ZT (https://oci.zt) to avoid external hairpinning.
    mirrors:
      "oci.hanzo.ai":
        endpoint:
          - "${cfg.ociMirrorEndpoint}"
  '';

  clusterConfigYaml =
    let
      serverBlock = lib.optionalString (cfg.role == "server") ''
        write-kubeconfig: "${cfg.configDir}/kubeconfig.yaml"
        write-kubeconfig-mode: "0600"
        disable:
          - traefik
          - servicelb
        kube-apiserver-arg:
          - "oidc-issuer-url=${cfg.iamIssuer}"
          - "oidc-client-id=${cfg.iamClientId}"
          - "oidc-username-claim=email"
          - "oidc-groups-claim=groups"
          - "oidc-username-prefix=hanzo:"
          - "oidc-groups-prefix=hanzo:"
      '';
      runtimeBlock = lib.optionalString cfg.hanzoVm ''
        container-runtime-endpoint: "${cfg.vmZapEndpoint}"
      '';
    in
    ''
      # Managed declaratively by Hanzo OS (hanzo.clusterVm).
      # Canonical config directory: ${cfg.configDir} (drop-ins in ${cfg.configDir}/config.yaml.d)
      data-dir: "${cfg.dataDir}"
      private-registry: "${cfg.configDir}/registries.yaml"
      system-default-registry: "${cfg.systemDefaultRegistry}"
    '' + serverBlock + runtimeBlock;

  rootfsImage = pkgs.callPackage "${modulesPath}/../lib/make-ext4-fs.nix" {
    storePaths = [ config.system.build.toplevel ];
    volumeLabel = "hanzo-root";
    compressImage = false;
    populateImageCommands = ''
      mkdir -p ./files/etc/hanzo/config.yaml.d \
        ./files/var/lib/hanzo/k8s \
        ./files/var/lib/hanzo/storage \
        ./files/var/lib/hanzo-zt \
        ./files/var/lib/kubelet \
        ./files/etc/cni/net.d \
        ./files/opt/cni/bin \
        ./files/run/hanzo-vm \
        ./files/run/hanzo-join \
        ./files/run/hanzo-guest \
        ./files/run/hanzo-bin \
        ./files/run/hanzo-cni \
        ./files/sys/fs/bpf \
        ./files/sbin \
        ./files/nix/var/nix/profiles
      touch ./files/etc/NIXOS
      ln -s ${config.system.build.toplevel} ./files/nix/var/nix/profiles/system
      ln -s ${config.system.build.toplevel}/init ./files/sbin/init
    '';
  };

  hanzoVmBundle = pkgs.runCommand "hanzo-os-cluster-vm-${pkgs.stdenv.hostPlatform.uname.processor}" { } ''
    mkdir -p "$out"
    ln -s "${config.boot.kernelPackages.kernel}/${config.system.boot.loader.kernelFile}" "$out/${config.system.boot.loader.kernelFile}"
    ln -s "${config.system.build.initialRamdisk}/${config.system.boot.loader.initrdFile}" "$out/initramfs.cpio.gz"
    ln -s "${rootfsImage}" "$out/rootfs.ext4"
    printf 'hanzo-os-cluster\n' > "$out/rootfs.ext4.profile"
    printf 'init=%s/init root=/dev/vda rootfstype=ext4 rw console=%s,115200n8\n' \
      "${config.system.build.toplevel}" "${consoleDev}" > "$out/kernel-cmdline.txt"
  '';
in
{
  imports = [
    "${modulesPath}/profiles/minimal.nix"
    ./headless.nix
  ];

  options.hanzo.clusterVm = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable declarative Hanzo OS cluster-node VM guest profile for hanzo-vm.";
    };

    role = lib.mkOption {
      type = lib.types.enum [ "server" "agent" ];
      default = "server";
      description = "Cluster node role inside the hanzo-vm guest (server or agent).";
    };

    configDir = lib.mkOption {
      type = lib.types.str;
      default = "/etc/hanzo";
      description = "Canonical Hanzo cluster configuration directory.";
    };

    dataDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/hanzo/k8s";
      description = "Canonical Hanzo Kubernetes state directory.";
    };

    ociMirrorEndpoint = lib.mkOption {
      type = lib.types.str;
      default = "https://oci.zt";
      description = "Native Hanzo ZT Pure-PQ TLS 1.3 OCI mirror endpoint for oci.hanzo.ai (eliminates external hairpinning; .svc.cluster.local forbidden).";
    };

    systemDefaultRegistry = lib.mkOption {
      type = lib.types.str;
      default = "oci.hanzo.ai";
      description = "Default OCI registry for cluster system images.";
    };

    hanzoVm = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Use native binary ZAP hanzo-vm runtime inside the cluster node.";
    };

    vmZapEndpoint = lib.mkOption {
      type = lib.types.str;
      default = "zap+unix:///run/hanzo-vm/zap.sock";
      description = "Native ZAP socket endpoint for hanzo-vm CRI.";
    };

    iamIssuer = lib.mkOption {
      type = lib.types.str;
      default = "https://hanzo.id";
      description = "Hanzo IAM OIDC issuer URL.";
    };

    iamClientId = lib.mkOption {
      type = lib.types.str;
      default = "hanzo-kube";
      description = "Hanzo IAM OIDC client ID.";
    };

    quasarConsensus = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable Quasar 5/5 consensus configuration in hanzod.";
    };

    quasarZapEndpoint = lib.mkOption {
      type = lib.types.str;
      default = "zap+pq://127.0.0.1:9182";
      description = "Pure-PQ Quasar ZAP consensus endpoint for hanzod.";
    };

    k8sPackage = lib.mkOption {
      type = lib.types.package;
      default = pkgs.k3s;
      defaultText = lib.literalExpression "pkgs.k3s";
      description = "Fallback Kubernetes binary package when /run/hanzo-bin/k3s is not bind-mounted from the host.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = lib.hasPrefix "/etc/" cfg.configDir;
        message = "hanzo.clusterVm.configDir must live under /etc/ (default: /etc/hanzo).";
      }
      {
        assertion = !(lib.hasPrefix "http://" cfg.ociMirrorEndpoint);
        message = "Plaintext http:// OCI mirror endpoints are forbidden; use Pure-PQ TLS 1.3 https://";
      }
      {
        assertion =
          !(lib.hasInfix ".svc.cluster.local" cfg.ociMirrorEndpoint)
          && !(lib.hasInfix ".hanzo.svc" cfg.ociMirrorEndpoint)
          && (builtins.match "^https://[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)*\\.zt(:[0-9]+)?(/.*)?$" cfg.ociMirrorEndpoint != null);
        message = "ociMirrorEndpoint must use native Hanzo ZT Pure-PQ TLS 1.3 (https://*.zt, default https://oci.zt); .svc.cluster.local and .hanzo.svc DNS are forbidden";
      }
      {
        assertion = !(lib.hasPrefix "http://" cfg.iamIssuer);
        message = "Plaintext http:// IAM issuer is forbidden; use https://";
      }
      {
        assertion =
          lib.hasPrefix "zap+unix://" cfg.vmZapEndpoint
          || lib.hasPrefix "zap+pq://" cfg.vmZapEndpoint
          || lib.hasPrefix "zap+tcp://" cfg.vmZapEndpoint;
        message = "vmZapEndpoint must use native binary ZAP (zap+unix:// or Pure-PQ zap+pq://)";
      }
      {
        assertion = !cfg.quasarConsensus || lib.hasPrefix "zap+pq://" cfg.quasarZapEndpoint;
        message = "quasarZapEndpoint must use Pure-PQ zap+pq://";
      }
    ];

    networking.hostName = lib.mkOverride 900 "hanzo-cluster-vm";
    networking.useDHCP = lib.mkDefault true;

    # Direct kernel + initrd + ext4 rootfs boot via hanzo-vm (no GRUB/EFI bootloader inside guest).
    boot.loader.grub.enable = lib.mkForce false;
    boot.loader.systemd-boot.enable = lib.mkForce false;

    boot.initrd.availableKernelModules = [
      "virtio_pci"
      "virtio_blk"
      "virtio_net"
      "virtio_console"
      "virtio_mmio"
      "virtiofs"
      "vmw_vsock_virtio_transport"
      "ext4"
      "overlay"
    ];

    boot.kernelModules = [
      "br_netfilter"
      "overlay"
      "nf_conntrack"
      "vmw_vsock_virtio_transport"
    ];

    boot.kernelParams = [
      "console=${consoleDev},115200n8"
    ];

    fileSystems."/" = lib.mkOverride 900 {
      device = "/dev/vda";
      fsType = "ext4";
      autoResize = true;
      options = [ "noatime" ];
    };

    # Disable host-level podman inside the minimal cluster VM; workloads run via hanzo-vm ZAP CRI.
    virtualisation.podman.enable = lib.mkForce false;

    environment.systemPackages = with pkgs; [
      cacert
      conntrack-tools
      coreutils
      curl
      e2fsprogs
      ethtool
      fuse-overlayfs
      iproute2
      ipset
      iptables
      jq
      kubectl
      nftables
      procps
      socat
      util-linux
      hanzoPkgs.hanzod
    ];

    environment.etc = {
      "hanzo/registries.yaml" = {
        text = registriesYaml;
        mode = "0644";
      };
      "hanzo/config.yaml" = {
        text = clusterConfigYaml;
        mode = "0600";
      };
    };

    environment.sessionVariables = {
      HANZO_CONFIG_DIR = cfg.configDir;
      HANZO_DATA_DIR = cfg.dataDir;
      HANZO_VM_RUNTIME = "hanzo-vm";
      HANZO_VM_ZAP_ENDPOINT = cfg.vmZapEndpoint;
      HANZO_QUASAR_QUORUM = lib.mkIf cfg.quasarConsensus "5/5";
      HANZO_QUASAR_ZAP_ENDPOINT = cfg.quasarZapEndpoint;
      KUBECONFIG = "${cfg.configDir}/kubeconfig.yaml";
    };

    systemd.tmpfiles.rules = [
      "d ${cfg.configDir} 0755 root root -"
      "d ${cfg.configDir}/config.yaml.d 0750 root root -"
      "d ${cfg.dataDir} 0750 root root -"
      "d /var/lib/hanzo/storage 0755 root root -"
      "d /var/lib/hanzo-zt 0750 root root -"
      "d /run/hanzo-vm 0755 root root -"
      "d /run/hanzo-join 0750 root root -"
      "d /run/hanzo-guest 0755 root root -"
      "d /run/hanzo-bin 0755 root root -"
      "d /run/hanzo-cni 0755 root root -"
    ];

    # Export Quasar 5/5 consensus settings to hanzod inside the cluster VM.
    systemd.services.hanzod.environment = lib.mkIf cfg.quasarConsensus {
      HANZO_QUASAR_CONSENSUS = "1";
      HANZO_QUASAR_QUORUM = "5/5";
      HANZO_QUASAR_ZAP_ENDPOINT = cfg.quasarZapEndpoint;
      HANZO_VM_ZAP_ENDPOINT = cfg.vmZapEndpoint;
    };

    systemd.services.hanzo-k8s = {
      description = "Hanzo Kubernetes Runtime (hanzo-k8s ${cfg.role} on Hanzo OS VM)";
      wantedBy = [ "multi-user.target" ];
      after = [ "local-fs.target" "network-online.target" "hanzod.service" ];
      wants = [ "local-fs.target" "network-online.target" ];
      path = with pkgs; [
        conntrack-tools
        coreutils
        e2fsprogs
        ethtool
        fuse-overlayfs
        iproute2
        ipset
        iptables
        kmod
        nftables
        socat
        util-linux
      ];
      environment = {
        HANZO_CONFIG_DIR = cfg.configDir;
        HANZO_DATA_DIR = cfg.dataDir;
        HANZO_VM_ZAP_ENDPOINT = cfg.vmZapEndpoint;
        KUBECONFIG = "${cfg.configDir}/kubeconfig.yaml";
      };
      serviceConfig = {
        Type = if cfg.role == "server" then "notify" else "exec";
        ExecStart = pkgs.writeShellScript "hanzo-k8s-start" ''
          set -euo pipefail
          BIN="${cfg.k8sPackage}/bin/k3s"
          if [ -x /run/hanzo-bin/k3s ]; then
            BIN=/run/hanzo-bin/k3s
          elif [ -x /run/hanzo-bin/hanzo-k8s ]; then
            BIN=/run/hanzo-bin/hanzo-k8s
          fi
          exec "$BIN" ${cfg.role} \
            --config="${cfg.configDir}/config.yaml" \
            ${lib.optionalString cfg.hanzoVm "--hanzo-vm"}
        '';
        KillMode = "process";
        Delegate = true;
        LimitNOFILE = 2097152;
        LimitNPROC = "infinity";
        LimitCORE = "infinity";
        TasksMax = "infinity";
        CPUQuota = "400%";
        TimeoutStopSec = 15;
        Restart = "always";
        RestartSec = "5s";
      };
    };

    networking.firewall.allowedTCPPorts = [
      22
      2380
      2381
      3690
      6443
      9182
      10250
    ];

    system.build = {
      hanzoVmRootfs = rootfsImage;
      inherit hanzoVmBundle;
    };
  };
}
