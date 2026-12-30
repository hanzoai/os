# Declarative native host services & cgroup resource budgets for Hanzo OS.
#
# Keeps core low-latency and accelerator-bound daemons (`hanzod`, `enso`, `kai`,
# `zen`) NATIVE on the host under systemd cgroup v2 controls (`MemoryHigh`,
# `MemoryMax`, `CPUQuota`, `IOWeight`) rather than moving them into k8s/k3s.
#
# Local-first by construction:
#   - Binds loopback by default (`127.0.0.1`) and orders after `local-fs.target`
#     and `network.target` — never blocks startup on external internet or cloud
#     control-plane reachability (`network-online.target` is NOT required).
#   - Zero inline secrets: any optional credentials come strictly from runtime
#     `environmentFile` / `tokenFile` paths outside the Nix store.
{ config, lib, ... }:

let
  cfg = config.hanzo.nativeServices;
  acc = config.hanzo.accelerator;

  resourceOptions = defaults: {
    memoryLow = lib.mkOption {
      type = lib.types.str;
      default = defaults.memoryLow or "";
      description = "Best-effort cgroup memory protection floor (systemd MemoryLow, empty disables).";
    };

    memoryHigh = lib.mkOption {
      type = lib.types.str;
      default = defaults.memoryHigh;
      description = "Soft cgroup memory throttling threshold (systemd MemoryHigh).";
    };

    memoryMax = lib.mkOption {
      type = lib.types.str;
      default = defaults.memoryMax;
      description = "Hard cgroup memory cap (systemd MemoryMax).";
    };

    oomScoreAdjust = lib.mkOption {
      type = lib.types.nullOr (lib.types.ints.between (-1000) 1000);
      default = defaults.oomScoreAdjust or null;
      description = "Optional OOMScoreAdjust (negative protects critical daemons like hanzod).";
    };

    cpuQuota = lib.mkOption {
      type = lib.types.str;
      default = defaults.cpuQuota;
      description = "CPU bandwidth cap (systemd CPUQuota, e.g. '200%' or '' for unbounded).";
    };

    ioWeight = lib.mkOption {
      type = lib.types.ints.between 1 10000;
      default = defaults.ioWeight;
      description = "Relative block I/O scheduling weight (systemd IOWeight, default 100).";
    };

    nice = lib.mkOption {
      type = lib.types.ints.between (-20) 19;
      default = defaults.nice;
      description = "Process scheduling nice value.";
    };

    timeoutStopSec = lib.mkOption {
      type = lib.types.str;
      default = defaults.timeoutStopSec;
      description = "Graceful drain/stop timeout before SIGKILL.";
    };
  };

  localFirstEnv = lib.optionalAttrs cfg.localFirst {
    HANZO_LOCAL_FIRST = "1";
    HANZO_CLOUD_OPTIONAL = "1";
    HANZO_OFFLINE_CAPABLE = "1";
  };

  mkBudgetConfig = res: {
    MemoryAccounting = true;
    CPUAccounting = true;
    IOAccounting = true;
    MemoryHigh = res.memoryHigh;
    MemoryMax = res.memoryMax;
    IOWeight = res.ioWeight;
    Nice = res.nice;
    TimeoutStopSec = res.timeoutStopSec;
  } // lib.optionalAttrs (res.memoryLow != "") {
    MemoryLow = res.memoryLow;
  } // lib.optionalAttrs (res.oomScoreAdjust != null) {
    OOMScoreAdjust = res.oomScoreAdjust;
  } // lib.optionalAttrs (res.cpuQuota != "") {
    CPUQuota = res.cpuQuota;
  };

  mkNativeUnit = {
    name,
    description,
    svcCfg,
    execStart,
    extraEnv ? { },
    useAccelerator ? false,
    limitNOFILE ? 2097152,
    oomAvoid ? false,
  }:
    lib.mkIf (cfg.enable && svcCfg.enable) {
      systemd.services.${name} = {
        inherit description;
        # Local-first: start cleanly with only local filesystem & loopback network.
        after = [ "local-fs.target" "network.target" ];
        wants = [ "local-fs.target" ];
        wantedBy = [ "multi-user.target" ];
        environment =
          localFirstEnv
          // lib.optionalAttrs useAccelerator acc.environment
          // extraEnv
          // svcCfg.extraEnvironment;
        serviceConfig =
          (mkBudgetConfig svcCfg.resources)
          // {
            Type = "simple";
            User = cfg.user;
            Group = cfg.group;
            ExecStart = execStart;
            Restart = "always";
            RestartSec = "3s";
            LimitNOFILE = limitNOFILE;
            NoNewPrivileges = true;
            PrivateTmp = true;
          }
          // lib.optionalAttrs oomAvoid {
            ManagedOOMPreference = "avoid";
          }
          // lib.optionalAttrs (svcCfg.environmentFile != null) {
            EnvironmentFile = "-${toString svcCfg.environmentFile}";
          };
      };
    };
in
{
  options.hanzo.nativeServices = {
    enable = lib.mkEnableOption "Hanzo declarative native host services (hanzod, enso, kai, zen)";

    localFirst = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Guarantee local-first operation with zero mandatory cloud connectivity.
        Services boot on loopback without waiting for internet or external IAM.
      '';
    };

    user = lib.mkOption {
      type = lib.types.str;
      default = "hanzo";
      description = "System user running native Hanzo daemons.";
    };

    group = lib.mkOption {
      type = lib.types.str;
      default = "hanzo";
      description = "System group running native Hanzo daemons.";
    };

    hanzod = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Run native hanzod daemon with embedded pure-Rust HA failover proxy.";
      };

      execPath = lib.mkOption {
        type = lib.types.str;
        default = "/usr/local/bin/hanzod";
        description = "Path to the native hanzod binary.";
      };

      haEnabled = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable embedded native-Rust Quasar+ZAP HA consensus subsystem.";
      };

      haProxyEnabled = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable embedded native-Rust HA failover proxy inside hanzod.";
      };

      haProxyPeers = lib.mkOption {
        type = lib.types.str;
        default = "";
        example = "host-a=addr-a,host-b=addr-b:5433";
        description = "Optional comma-separated HA proxy peer list; empty runs single-node local-first.";
      };

      environmentFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Optional runtime-only EnvironmentFile path outside the Nix store.";
      };

      extraEnvironment = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
        description = "Additional non-secret environment variables for hanzod.";
      };

      resources = resourceOptions {
        memoryLow = "512M";
        memoryHigh = "3G";
        memoryMax = "4G";
        oomScoreAdjust = -500;
        cpuQuota = "200%";
        ioWeight = 200;
        nice = -10;
        timeoutStopSec = "15s";
      };
    };

    enso = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Run native Enso local engine on host (not in k8s).";
      };

      execPath = lib.mkOption {
        type = lib.types.str;
        default = "/usr/local/bin/enso";
        description = "Path to the native Enso engine binary.";
      };

      httpAddr = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1:8080";
        description = "HTTP listen address for native Enso.";
      };

      rpcAddr = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1:4100";
        description = "Internal RPC listen address for native Enso.";
      };

      environmentFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Optional runtime-only EnvironmentFile path outside the Nix store.";
      };

      extraEnvironment = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
        description = "Additional non-secret environment variables for Enso.";
      };

      resources = resourceOptions {
        memoryHigh = "4G";
        memoryMax = "6G";
        cpuQuota = "400%";
        ioWeight = 150;
        nice = 0;
        timeoutStopSec = "15s";
      };
    };

    kai = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Run native Kai accelerator-backed decision/model service on host (not in k8s).";
      };

      execPath = lib.mkOption {
        type = lib.types.str;
        default = "/usr/local/bin/kai";
        description = "Path to the native Kai binary.";
      };

      listenAddr = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1:8082";
        description = "Listen address for native Kai.";
      };

      modelsDir = lib.mkOption {
        type = lib.types.str;
        default = "/var/lib/hanzo/kai-models";
        description = "Local filesystem directory containing Kai model weights.";
      };

      environmentFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Optional runtime-only EnvironmentFile path outside the Nix store.";
      };

      extraEnvironment = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
        description = "Additional non-secret environment variables for Kai.";
      };

      resources = resourceOptions {
        memoryHigh = "16G";
        memoryMax = "24G";
        cpuQuota = "600%";
        ioWeight = 150;
        nice = 0;
        timeoutStopSec = "20s";
      };
    };

    zen = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Run native Zen local model router on host (not in k8s).";
      };

      execPath = lib.mkOption {
        type = lib.types.str;
        default = "/usr/local/bin/zen";
        description = "Path to the native Zen router binary.";
      };

      httpAddr = lib.mkOption {
        type = lib.types.str;
        default = "http://127.0.0.1:8081";
        description = "HTTP listen address for native Zen.";
      };

      rpcAddr = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1:4101";
        description = "Internal RPC listen address for native Zen.";
      };

      environmentFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Optional runtime-only EnvironmentFile path outside the Nix store.";
      };

      extraEnvironment = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
        description = "Additional non-secret environment variables for Zen.";
      };

      resources = resourceOptions {
        memoryHigh = "4G";
        memoryMax = "6G";
        cpuQuota = "400%";
        ioWeight = 150;
        nice = 0;
        timeoutStopSec = "15s";
      };
    };
  };

  config = lib.mkMerge [
    (mkNativeUnit {
      name = "hanzo-hanzod";
      description = "Hanzo Unified Node Daemon (hanzod + native-rust HA proxy)";
      svcCfg = cfg.hanzod;
      execStart = cfg.hanzod.execPath;
      useAccelerator = true;
      limitNOFILE = 2097152;
      oomAvoid = true;
      extraEnv =
        {
          HANZO_HA_ENABLED = if cfg.hanzod.haEnabled then "1" else "0";
          HANZO_HA_BACKEND = "quasar";
          HANZO_HA_ADAPTER = "zap-only";
          HANZO_HA_PROXY = if cfg.hanzod.haProxyEnabled then "1" else "0";
          HANZO_VM_RUNTIME = "hanzo-vm";
          HANZO_VFS_PROVIDER = "hanzoai/vfs";
          HANZO_GPU_SCHEDULER = "hanzod";
        }
        // lib.optionalAttrs (cfg.hanzod.haProxyPeers != "") {
          HANZO_HA_PROXY_PEERS = cfg.hanzod.haProxyPeers;
        };
    })

    (mkNativeUnit {
      name = "hanzo-enso";
      description = "Hanzo Native Local Enso Engine";
      svcCfg = cfg.enso;
      execStart = cfg.enso.execPath;
      useAccelerator = true;
      extraEnv = {
        ENGINE_HTTP_ADDR = cfg.enso.httpAddr;
        ENGINE_ADDR = cfg.enso.rpcAddr;
      };
    })

    (mkNativeUnit {
      name = "hanzo-kai";
      description = "Hanzo Native Local Kai Decision Service";
      svcCfg = cfg.kai;
      execStart = "${cfg.kai.execPath} serve --addr ${cfg.kai.listenAddr} --models ${cfg.kai.modelsDir} --device ${acc.device}";
      useAccelerator = true;
    })

    (mkNativeUnit {
      name = "hanzo-zen";
      description = "Hanzo Native Local Zen Router";
      svcCfg = cfg.zen;
      execStart = cfg.zen.execPath;
      useAccelerator = true;
      extraEnv = {
        ZEN_HTTP_ADDR = cfg.zen.httpAddr;
        ZEN_ADDR = cfg.zen.rpcAddr;
      };
    })
  ];
}
