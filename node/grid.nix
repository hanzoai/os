# grid, as a Hanzo OS system module.
#
# What this replaces is a config.yaml and a unit file edited by hand on each
# machine, read only at start, reconciled by nothing — so a rebuilt node lost
# every line and the lines were load-bearing. Here the node IS the expression,
# and `hanzo-os rollback` undoes a bad one atomically instead of leaving
# someone to remember what it used to say.
{ config, lib, pkgs, ... }:

let
  cfg = config.hanzo.grid;
  registriesYaml = ''
    # Managed declaratively by Hanzo OS (hanzo.grid).
    # Mirrors oci.hanzo.ai directly over native Hanzo ZT (https://oci.zt) (zero external hairpinning).
    mirrors:
      "oci.hanzo.ai":
        endpoint:
          - "${cfg.ociMirrorEndpoint}"
  '';
in
{
  options.hanzo.grid = {
    enable = lib.mkEnableOption "grid — this machine is part of the cluster";

    role = lib.mkOption {
      type = lib.types.enum [ "server" "node" ];
      default = "node";
      description = "server runs the control plane; node joins one.";
    };

    configDir = lib.mkOption {
      type = lib.types.str;
      default = "/etc/hanzo";
      description = "Canonical Hanzo Kubernetes configuration directory.";
    };

    dataDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/hanzo/k8s";
      description = "Canonical Hanzo Kubernetes state directory.";
    };

    ociMirrorEndpoint = lib.mkOption {
      type = lib.types.str;
      default = "https://oci.zt";
      description = "Native Hanzo ZT Pure-PQ TLS 1.3 OCI mirror endpoint for oci.hanzo.ai (.svc.cluster.local forbidden).";
    };

    systemDefaultRegistry = lib.mkOption {
      type = lib.types.str;
      default = "oci.hanzo.ai";
      description = "Default OCI registry for cluster system images.";
    };

    hanzoVm = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Use native binary ZAP hanzo-vm runtime (zap+unix:///run/hanzo-vm/zap.sock).";
    };

    vmZapEndpoint = lib.mkOption {
      type = lib.types.str;
      default = "zap+unix:///run/hanzo-vm/zap.sock";
      description = "Native ZAP socket endpoint for hanzo-vm CRI.";
    };

    serverAddr = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "https://<server>:6443. Empty on the server itself.";
    };

    tokenFile = lib.mkOption {
      type = lib.types.path;
      description = ''
        Path to the join token, read at start and never in the store — a store
        path is world-readable, which is the whole reason this is a file and not
        a string.
      '';
    };

    nodeIp = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = ''
        The address this node is reached at. Name it when the machine has more
        than one and the right one is not the default route's: on the cable
        rather than the wifi, for instance.
      '';
    };

    flannelIface = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = ''
        flannel does NOT follow nodeIp. Given no interface it binds the one
        holding the default route, so a node addressed on a second link ends up
        with its data plane crossing the first — half migrated, which is worse
        than either end alone.
      '';
    };

    labels = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      example = { "hanzo.ai/arch" = "amd64"; };
    };

    taints = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "hanzo.ai/no-ci=true:NoSchedule" ];
      description = ''
        A NoSchedule taint excludes EVERYTHING without a matching toleration, so
        it admits by exception rather than refusing by exception. On a cluster
        with one node of an architecture, that is the whole fleet.
      '';
    };

    imageGc = {
      high = lib.mkOption {
        type = lib.types.int;
        default = 92;
        description = ''
          A PERCENTAGE of the whole filesystem. The kubelet's default 85 sits at
          819G of a 964G disk — a line a node with a hundred images in use
          crosses and cannot get back under, after which it runs GC every few
          minutes, fails, and evicts LIVE images instead. The eviction floor
          below is what actually protects the node, and it is absolute.
        '';
      };
      low = lib.mkOption { type = lib.types.int; default = 85; };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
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
        assertion =
          lib.hasPrefix "zap+unix://" cfg.vmZapEndpoint
          || lib.hasPrefix "zap+pq://" cfg.vmZapEndpoint
          || lib.hasPrefix "zap+tcp://" cfg.vmZapEndpoint;
        message = "vmZapEndpoint must use native binary ZAP (zap+unix:// or Pure-PQ zap+pq://)";
      }
    ];

    environment.etc."hanzo/registries.yaml" = lib.mkDefault {
      text = registriesYaml;
      mode = "0644";
    };

    environment.sessionVariables = {
      HANZO_CONFIG_DIR = cfg.configDir;
      HANZO_DATA_DIR = cfg.dataDir;
      HANZO_VM_ZAP_ENDPOINT = cfg.vmZapEndpoint;
      KUBECONFIG = lib.mkDefault "${cfg.configDir}/kubeconfig.yaml";
    };

    systemd.tmpfiles.rules = [
      "d ${cfg.configDir} 0755 root root -"
      "d ${cfg.dataDir} 0750 root root -"
    ];

    services.k3s = {
      enable = true;
      role = cfg.role;
      tokenFile = cfg.tokenFile;
      serverAddr = cfg.serverAddr;

      extraFlags =
        [
          "--data-dir=${cfg.dataDir}"
          "--private-registry=${cfg.configDir}/registries.yaml"
          "--system-default-registry=${cfg.systemDefaultRegistry}"
        ]
        ++ (lib.optionals (cfg.role == "server") [
          "--write-kubeconfig=${cfg.configDir}/kubeconfig.yaml"
          "--write-kubeconfig-mode=0600"
        ])
        ++ (lib.optionals cfg.hanzoVm [
          "--hanzo-vm"
          "--container-runtime-endpoint=${cfg.vmZapEndpoint}"
        ])
        ++ (lib.optionals (cfg.nodeIp != "") [ "--node-ip=${cfg.nodeIp}" ])
        ++ (lib.optionals (cfg.flannelIface != "") [ "--flannel-iface=${cfg.flannelIface}" ])
        ++ (lib.mapAttrsToList (k: v: "--node-label=${k}=${v}") cfg.labels)
        ++ (map (t: "--node-taint=${t}") cfg.taints)
        ++ [
          # k3s's stock eviction-hard REPLACES the kubelet's default threshold
          # set rather than extending it, so a node left on it has no
          # memory.available signal at all and the eviction manager can never
          # fire on memory pressure. With swap and failSwapOn=false the machine
          # swaps until it stops answering.
          "--kubelet-arg=eviction-hard=memory.available<4Gi,nodefs.available<20Gi,nodefs.inodesFree<5%,imagefs.available<20Gi"
          "--kubelet-arg=eviction-soft=memory.available<8Gi,nodefs.available<40Gi,imagefs.available<40Gi"
          "--kubelet-arg=eviction-soft-grace-period=memory.available=1m30s,nodefs.available=2m,imagefs.available=2m"
          "--kubelet-arg=image-gc-high-threshold=${toString cfg.imageGc.high}"
          "--kubelet-arg=image-gc-low-threshold=${toString cfg.imageGc.low}"
          "--kubelet-arg=max-pods=250"
        ];
    };

    # br_netfilter and overlay before start, every boot. The unit does this by
    # hand today and a machine that reboots without them comes back with a
    # network that half works.
    boot.kernelModules = [ "br_netfilter" "overlay" ];

    networking.firewall.allowedTCPPorts = lib.mkIf (cfg.role == "server") [ 6443 ];
  };
}
