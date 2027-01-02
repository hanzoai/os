# modules/system/cluster-vm.nix — Native Hanzo OS (declarative NixOS) cluster-node VM guest image.
# Runs inside hanzo-vm on dgx (aarch64) and evo/van (x86_64).
# Wires canonical /etc/hanzo & /var/lib/hanzo paths, local oci.hanzo.ai mirror (zero Cloudflare hairpin),
# native hanzo-vm ZAP runtime (zap+unix:///run/hanzo-vm/zap.sock), hanzod (Quasar 5/5 consensus),
# native Hanzo Kubernetes (hanzoai/k3s), and SOTA I/O + unified hanzo-vfs tuning (perf-io.nix).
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
        ./files/etc/hanzo/pki \
        ./files/var/lib/hanzo/k8s/server/tls/etcd \
        ./files/var/lib/hanzo/storage \
        ./files/var/lib/hanzo/vfs \
        ./files/var/lib/hanzo/vfs-journal \
        ./files/var/cache/hanzo-vfs \
        ./files/var/lib/hanzo-zt \
        ./files/var/lib/kubelet \
        ./files/etc/cni/net.d \
        ./files/opt/cni/bin \
        ./files/run/hanzo-vm \
        ./files/run/hanzo-build \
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
    ./perf-io.nix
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

    pkiDir = lib.mkOption {
      type = lib.types.str;
      default = "/etc/hanzo/pki";
      description = "Canonical native Hanzo Root CA and cluster PKI directory.";
    };

    caCertFile = lib.mkOption {
      type = lib.types.str;
      default = "${cfg.pkiDir}/ca.crt";
      defaultText = lib.literalExpression ''"''${config.hanzo.clusterVm.pkiDir}/ca.crt"'';
      description = "Native Hanzo Root CA trust anchor path inside the cluster VM.";
    };

    caBundleFile = lib.mkOption {
      type = lib.types.str;
      default = "${cfg.pkiDir}/ca-bundle.crt";
      defaultText = lib.literalExpression ''"''${config.hanzo.clusterVm.pkiDir}/ca-bundle.crt"'';
      description = "Combined system + native Hanzo Root CA trust bundle path.";
    };

    caCertificateFiles = lib.mkOption {
      type = lib.types.listOf lib.types.path;
      default = [ ];
      description = "Declarative native Hanzo Root CA PEM files wired into security.pki.certificateFiles and /etc/hanzo/pki/ca.crt.";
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
      default = "zap+pq://local.zt:9999";
      description = "Unified Pure-PQ ZAP consensus endpoint for hanzod (multiplexed over *.zt :9999).";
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
          || lib.hasPrefix "zap+pq://" cfg.vmZapEndpoint;
        message = "vmZapEndpoint must use native binary ZAP (zap+unix:// or Pure-PQ zap+pq://)";
      }
      {
        assertion = !cfg.quasarConsensus || lib.hasPrefix "zap+pq://" cfg.quasarZapEndpoint;
        message = "quasarZapEndpoint must use Pure-PQ zap+pq://";
      }
      {
        assertion = lib.hasPrefix "/etc/" cfg.pkiDir;
        message = "hanzo.clusterVm.pkiDir must live under /etc/ (default: /etc/hanzo/pki).";
      }
    ];

    security.pki.certificateFiles = cfg.caCertificateFiles;

    hanzo.perfIo.enable = lib.mkDefault true;
    hanzo.vfs = {
      enable = lib.mkDefault true;
      caCert = lib.mkDefault cfg.caCertFile;
    };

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
      options = [ "noatime" "nodiratime" "lazytime" ];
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
      openssl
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
    } // lib.optionalAttrs (cfg.caCertificateFiles != [ ]) {
      "${lib.removePrefix "/etc/" cfg.caCertFile}" = {
        text = lib.concatMapStrings (p: builtins.readFile p + "\n") cfg.caCertificateFiles;
        mode = "0644";
      };
    };

    environment.sessionVariables = {
      HANZO_CONFIG_DIR = cfg.configDir;
      HANZO_DATA_DIR = cfg.dataDir;
      HANZO_PKI_DIR = cfg.pkiDir;
      HANZO_CA_FILE = cfg.caCertFile;
      HANZO_CA_BUNDLE = cfg.caBundleFile;
      SSL_CERT_FILE = cfg.caBundleFile;
      NIX_SSL_CERT_FILE = cfg.caBundleFile;
      SSL_CERT_DIR = "/etc/ssl/certs:${cfg.pkiDir}";
      HANZO_VM_RUNTIME = "hanzo-vm";
      HANZO_VM_ZAP_ENDPOINT = cfg.vmZapEndpoint;
      HANZO_QUASAR_QUORUM = lib.mkIf cfg.quasarConsensus "5/5";
      HANZO_QUASAR_ZAP_ENDPOINT = cfg.quasarZapEndpoint;
      KUBECONFIG = "${cfg.configDir}/kubeconfig.yaml";
    };

    systemd.tmpfiles.rules = [
      "d ${cfg.configDir} 0755 root root -"
      "d ${cfg.configDir}/config.yaml.d 0750 root root -"
      "d ${cfg.pkiDir} 0755 root root -"
      "d ${cfg.dataDir} 0750 root root -"
      "d ${cfg.dataDir}/server/tls 0700 root root -"
      "d ${cfg.dataDir}/server/tls/etcd 0700 root root -"
      "d /var/lib/hanzo/storage 0755 root root -"
      "d /var/lib/hanzo-zt 0750 root root -"
      "d /run/hanzo-vm 0755 root root -"
      "d /run/hanzo-join 0750 root root -"
      "d /run/hanzo-guest 0755 root root -"
      "d /run/hanzo-bin 0755 root root -"
      "d /run/hanzo-cni 0755 root root -"
    ];

    # Wire native Hanzo Root CA (/etc/hanzo/pki/ca.crt) into the system trust bundle
    # and pre-seed /var/lib/hanzo/k8s/server/tls/ before hanzod or hanzo-k8s starts,
    # enforcing strict TLS verification across the cluster VM.
    systemd.services.hanzo-pki-trust = {
      description = "Hanzo Native Root CA Trust & Control-Plane TLS Seeding";
      wantedBy = [ "multi-user.target" ];
      before = [ "hanzod.service" "hanzo-k8s.service" "network-online.target" ];
      requiredBy = [ "hanzo-k8s.service" ];
      after = [ "local-fs.target" ];
      path = with pkgs; [ coreutils openssl ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = pkgs.writeShellScript "hanzo-pki-trust-init" ''
          set -euo pipefail
          mkdir -p "${cfg.pkiDir}" /etc/ssl/certs

          # Accept runtime-injected Hanzo Root CA from guest/join mounts if /etc/hanzo/pki/ca.crt is not yet populated.
          if [ ! -s "${cfg.caCertFile}" ]; then
            for src in /run/hanzo-guest/pki/ca.crt /run/hanzo-join/ca.crt; do
              if [ -s "$src" ]; then
                install -m 0644 "$src" "${cfg.caCertFile}"
                break
              fi
            done
          fi
          if [ ! -s "${cfg.pkiDir}/ca.key" ]; then
            for src in /run/hanzo-guest/pki/ca.key /run/hanzo-join/ca.key; do
              if [ -s "$src" ]; then
                install -m 0600 "$src" "${cfg.pkiDir}/ca.key"
                break
              fi
            done
          fi

          # Assemble combined trust bundle (system CAs + native Hanzo Root CA).
          SYS_BUNDLE="${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
          TMP_BUNDLE="${cfg.caBundleFile}.tmp"
          cp -f "$SYS_BUNDLE" "$TMP_BUNDLE"
          if [ -s "${cfg.caCertFile}" ]; then
            printf '\n' >> "$TMP_BUNDLE"
            cat "${cfg.caCertFile}" >> "$TMP_BUNDLE"
            ln -sfn "${cfg.caCertFile}" /etc/ssl/certs/hanzo-root-ca.pem
          fi
          chmod 0644 "$TMP_BUNDLE"
          mv -f "$TMP_BUNDLE" "${cfg.caBundleFile}"

          ${lib.optionalString (cfg.role == "server") ''
            TLS_DIR="${cfg.dataDir}/server/tls"
            mkdir -p "$TLS_DIR/etcd"
            chmod 0700 "$TLS_DIR" "$TLS_DIR/etcd"

            if [ -s "${cfg.caCertFile}" ]; then
              install -m 0644 "${cfg.caCertFile}" "$TLS_DIR/hanzo-root-ca.crt"
            fi

            # 1. Pre-seed explicit CA pairs if provided under /etc/hanzo/pki or /run/hanzo-join/tls.
            for rel in server-ca client-ca request-header-ca etcd/server-ca etcd/peer-ca; do
              if [ ! -s "$TLS_DIR/$rel.crt" ] || [ ! -s "$TLS_DIR/$rel.key" ]; then
                for base in "${cfg.pkiDir}" /run/hanzo-guest/pki /run/hanzo-join/tls; do
                  if [ -s "$base/$rel.crt" ] && [ -s "$base/$rel.key" ]; then
                    install -m 0644 "$base/$rel.crt" "$TLS_DIR/$rel.crt"
                    install -m 0600 "$base/$rel.key" "$TLS_DIR/$rel.key"
                    break
                  fi
                done
              fi
            done

            # 2. If native Hanzo Root CA + private key are present, pre-seed subordinate CAs chained to /etc/hanzo/pki/ca.crt.
            if [ -s "${cfg.caCertFile}" ] && [ -s "${cfg.pkiDir}/ca.key" ]; then
              seed_sub_ca() {
                local rel="$1" cn="$2"
                if [ -s "$TLS_DIR/$rel.crt" ] && [ -s "$TLS_DIR/$rel.key" ]; then
                  return 0
                fi
                local tmpdir
                tmpdir="$(mktemp -d)"
                openssl ecparam -name prime256v1 -genkey -noout -out "$tmpdir/sub.key"
                openssl req -new -key "$tmpdir/sub.key" -subj "/O=Hanzo AI/CN=$cn" -out "$tmpdir/sub.csr"
                printf 'basicConstraints=critical,CA:TRUE\nkeyUsage=critical,digitalSignature,keyEncipherment,keyCertSign\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid:always\n' > "$tmpdir/ext.cnf"
                if openssl x509 -req -in "$tmpdir/sub.csr" \
                  -CA "${cfg.caCertFile}" -CAkey "${cfg.pkiDir}/ca.key" -CAcreateserial \
                  -out "$tmpdir/sub.crt" -days 3650 -sha256 -extfile "$tmpdir/ext.cnf" 2>/dev/null; then
                  cat "$tmpdir/sub.crt" "${cfg.caCertFile}" > "$TLS_DIR/$rel.crt"
                  chmod 0644 "$TLS_DIR/$rel.crt"
                  install -m 0600 "$tmpdir/sub.key" "$TLS_DIR/$rel.key"
                fi
                rm -rf "$tmpdir"
              }
              seed_sub_ca "server-ca" "hanzo-server-ca"
              seed_sub_ca "client-ca" "hanzo-client-ca"
              seed_sub_ca "request-header-ca" "hanzo-request-header-ca"
              seed_sub_ca "etcd/server-ca" "hanzo-etcd-server-ca"
              seed_sub_ca "etcd/peer-ca" "hanzo-etcd-peer-ca"
            fi
          ''}
        '';
      };
    };

    # Export Quasar 5/5 consensus settings and native Hanzo CA bundle to hanzod inside the cluster VM.
    systemd.services.hanzod.environment = {
      HANZO_PKI_DIR = cfg.pkiDir;
      HANZO_CA_FILE = cfg.caCertFile;
      HANZO_CA_BUNDLE = cfg.caBundleFile;
      SSL_CERT_FILE = cfg.caBundleFile;
      SSL_CERT_DIR = "/etc/ssl/certs:${cfg.pkiDir}";
    } // lib.optionalAttrs cfg.quasarConsensus {
      HANZO_QUASAR_CONSENSUS = "1";
      HANZO_QUASAR_QUORUM = "5/5";
      HANZO_QUASAR_ZAP_ENDPOINT = cfg.quasarZapEndpoint;
      HANZO_VM_ZAP_ENDPOINT = cfg.vmZapEndpoint;
    };

    systemd.services.hanzo-k8s = {
      description = "Hanzo Kubernetes Runtime (hanzo-k8s ${cfg.role} on Hanzo OS VM)";
      wantedBy = [ "multi-user.target" ];
      after = [ "local-fs.target" "hanzo-pki-trust.service" "network-online.target" "hanzod.service" ];
      wants = [ "local-fs.target" "hanzo-pki-trust.service" "network-online.target" ];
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
        HANZO_PKI_DIR = cfg.pkiDir;
        HANZO_CA_FILE = cfg.caCertFile;
        HANZO_CA_BUNDLE = cfg.caBundleFile;
        SSL_CERT_FILE = cfg.caBundleFile;
        NIX_SSL_CERT_FILE = cfg.caBundleFile;
        SSL_CERT_DIR = "/etc/ssl/certs:${cfg.pkiDir}";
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
      2381
      3690
      6443
      9999
      10250
    ];

    system.build = {
      hanzoVmRootfs = rootfsImage;
      inherit hanzoVmBundle;
    };
  };
}
