# SI @ Home, as a Hanzo OS system module.
#
# Turns any supported Linux machine into a local private AI server plus a
# leaderless Hanzo Mainnet AI Coin node (hanzod supervising hanzo-engine).
# Outbound network only: zero inbound firewall ports, zero UPnP, zero NAT
# forwarding. Hardware tuning belongs to hanzo-engine's built-in
# AutoHardwareProfile rather than a pile of fragile environment variables.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.hanzo.siAtHome;

  hanzodBin =
    if cfg.hanzodPackage != null then "${cfg.hanzodPackage}/bin/hanzod" else cfg.hanzodPath;

  engineBin =
    if cfg.enginePackage != null then "${cfg.enginePackage}/bin/hanzo-engine" else cfg.enginePath;

  # Non-secret declarative configuration written to /etc/hanzo/si-at-home.json.
  # walletAddressFile is intentionally excluded from the store and delivered at
  # runtime through systemd LoadCredential.
  configJson = builtins.toJSON (
    {
      profile = cfg.profile;
      mainnetUrl = cfg.mainnetUrl;
      settlementContract = cfg.settlementContract;
      evoEpochRegistry = cfg.evoEpochRegistry;
      workClasses = cfg.workClasses;
      modelTier = cfg.modelTier;
      localApiBind = cfg.localApiBind;
      onlyWhenOnAC = cfg.onlyWhenOnAC;
      pauseOnGameProcess = cfg.pauseOnGameProcess;
      dataDir = cfg.dataDir;
    }
    // lib.optionalAttrs (cfg.powerLimitWatts != null) {
      powerLimitWatts = cfg.powerLimitWatts;
    }
  );

  workClassesFlag = lib.optionalString (cfg.workClasses != [ ]) ''
    args+=(--work-classes ${lib.escapeShellArg (lib.concatStringsSep "," cfg.workClasses)})
  '';

  onlyOnAcFlag = lib.optionalString cfg.onlyWhenOnAC ''
    args+=(--only-on-ac)
  '';

  pauseOnGameFlag = lib.optionalString cfg.pauseOnGameProcess ''
    args+=(--pause-on-game-process)
  '';

  walletFlag = lib.optionalString (cfg.walletAddressFile != null) ''
    if [ -n "''${CREDENTIALS_DIRECTORY:-}" ] && [ -r "$CREDENTIALS_DIRECTORY/wallet-address" ]; then
      args+=(--wallet-address-file "$CREDENTIALS_DIRECTORY/wallet-address")
    else
      echo "hanzo-si-at-home: wallet credential unavailable; refusing to start" >&2
      exit 1
    fi
  '';

  startScript = pkgs.writeShellScript "hanzo-si-at-home-start" ''
    set -euo pipefail

    args=(
      --config /etc/hanzo/si-at-home.json
      --data-dir ${lib.escapeShellArg cfg.dataDir}
      --profile ${lib.escapeShellArg cfg.profile}
      --model-tier ${lib.escapeShellArg cfg.modelTier}
      --local-api-bind ${lib.escapeShellArg cfg.localApiBind}
      --mainnet-url ${lib.escapeShellArg cfg.mainnetUrl}
      --settlement-contract ${lib.escapeShellArg cfg.settlementContract}
      --evo-registry ${lib.escapeShellArg cfg.evoEpochRegistry}
      --engine-bin ${lib.escapeShellArg engineBin}
    )
    ${workClassesFlag}${onlyOnAcFlag}${pauseOnGameFlag}${walletFlag}
    exec ${lib.escapeShellArg hanzodBin} si-at-home "''${args[@]}"
  '';

  mkPowerCapScript =
    watts:
    pkgs.writeShellScript "hanzo-si-at-home-powercap" ''
      set -euo pipefail

      target_uw=$(( ${toString watts} * 1000000 ))
      for hwmon in /sys/class/drm/card*/device/hwmon/hwmon*; do
        [ -w "$hwmon/power1_cap" ] || continue
        cap="$target_uw"
        if [ -r "$hwmon/power1_cap_min" ]; then
          min_uw=$(cat "$hwmon/power1_cap_min")
          [ "$cap" -lt "$min_uw" ] && cap="$min_uw"
        fi
        if [ -r "$hwmon/power1_cap_max" ]; then
          max_uw=$(cat "$hwmon/power1_cap_max")
          [ "$cap" -gt "$max_uw" ] && cap="$max_uw"
        fi
        printf '%s\n' "$cap" > "$hwmon/power1_cap"
      done
    '';
in
{
  options.hanzo.siAtHome = {
    enable = lib.mkEnableOption "SI @ Home — local private AI and leaderless Hanzo Mainnet AI Coin node";

    profile = lib.mkOption {
      type = lib.types.enum [
        "auto"
        "bc250"
        "rog-ally-x"
        "gaming-pc"
      ];
      default = "auto";
      description = ''
        Hardware profile hint passed to hanzo-engine's built-in
        AutoHardwareProfile. Leave as "auto" to let the engine probe VRAM,
        unified memory bandwidth, and Vulkan/ROCm/CUDA capabilities directly.
      '';
    };

    mainnetUrl = lib.mkOption {
      type = lib.types.str;
      default = "https://api.hanzo.ai";
      description = ''
        Outbound control and relay endpoint for leaderless Hanzo Mainnet
        participation. All connections are initiated outbound — zero inbound
        ports or router forwarding are required.
      '';
    };

    settlementContract = lib.mkOption {
      type = lib.types.str;
      default = "0xc591B82e48bFeCC1c649925FCD11ae90018fd66F";
      description = ''
        Canonical Hanzo Mainnet (chainId 36963) PouiSettlement CREATE2 contract
        address used to settle Proof-of-Useful-Intelligence work receipts.
      '';
    };

    evoEpochRegistry = lib.mkOption {
      type = lib.types.str;
      default = "0xb5A54Dd0488906Ea8214822d2110d29bB3a348Ac";
      description = ''
        Canonical Hanzo Mainnet (chainId 36963) EvoEpochRegistry CREATE2
        contract address tracking verified evolutionary epoch checkpoints.
      '';
    };

    walletAddressFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      example = "/var/lib/hanzo/wallet-address";
      description = ''
        Path to a runtime file holding the Hanzo Mainnet AI Coin wallet address.
        Read via systemd LoadCredential and never copied into /nix/store, which
        is world-readable. Leave null to run local private AI only.
      '';
    };

    workClasses = lib.mkOption {
      type = lib.types.listOf (
        lib.types.enum [
          "inference"
          "rlvr-rollout"
          "blind-eval"
        ]
      );
      default = [
        "inference"
        "rlvr-rollout"
        "blind-eval"
      ];
      description = ''
        Mainnet work classes this node accepts when idle. Empty list restricts
        the node to local private inference only.
      '';
    };

    modelTier = lib.mkOption {
      type = lib.types.enum [
        "auto"
        "zen7-nano"
        "zen7-mini"
        "zen7-35b-a3b"
      ];
      default = "auto";
      description = ''
        Model tier to load. "auto" lets AutoHardwareProfile choose the largest
        tier that fits cleanly inside the device's memory and bandwidth budget.
      '';
    };

    localApiBind = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1:36900";
      description = ''
        Listen address for the private local OpenAI-compatible AI API. Defaults
        to loopback so local prompts stay on the machine.
      '';
    };

    onlyWhenOnAC = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Run only while connected to AC mains power. Uses systemd
        ConditionACPower and udev power_supply triggers so handhelds and laptops
        stop cleanly on unplug with zero polling wakeups.
      '';
    };

    pauseOnGameProcess = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Yield the GPU and release VRAM immediately whenever a gaming workload
        (Steam, Gamescope, Proton/Wine) is active, resuming once it exits.
      '';
    };

    powerLimitWatts = lib.mkOption {
      type = lib.types.nullOr (lib.types.ints.between 15 600);
      default = null;
      example = 140;
      description = ''
        Optional GPU board power cap in watts for quiet living-room consoles.
        Applied by a separate root oneshot unit via sysfs power1_cap (clamped to
        hardware min/max) so the main daemon stays unprivileged.
      '';
    };

    dataDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/hanzo";
      description = "Persistent state and model cache directory owned by the hanzo service user.";
    };

    hanzodPackage = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = null;
      description = "Optional Nix package providing bin/hanzod. Overrides hanzodPath when set.";
    };

    enginePackage = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = null;
      description = "Optional Nix package providing bin/hanzo-engine. Overrides enginePath when set.";
    };

    hanzodPath = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/hanzo/bin/hanzod";
      description = "Runtime path to hanzod when hanzodPackage is not supplied via flake inputs.";
    };

    enginePath = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/hanzo/bin/hanzo-engine";
      description = "Runtime path to hanzo-engine when enginePackage is not supplied via flake inputs.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion =
          cfg.walletAddressFile == null
          || !(lib.hasPrefix builtins.storeDir (toString cfg.walletAddressFile));
        message = "hanzo.siAtHome.walletAddressFile must be a runtime path outside ${builtins.storeDir} (the Nix store is world-readable).";
      }
      {
        assertion = builtins.match "^0x[0-9a-fA-F]{40}$" cfg.settlementContract != null;
        message = "hanzo.siAtHome.settlementContract must be a valid 20-byte hex EVM address matching ^0x[0-9a-fA-F]{40}$ (got ${cfg.settlementContract}).";
      }
      {
        assertion = builtins.match "^0x[0-9a-fA-F]{40}$" cfg.evoEpochRegistry != null;
        message = "hanzo.siAtHome.evoEpochRegistry must be a valid 20-byte hex EVM address matching ^0x[0-9a-fA-F]{40}$ (got ${cfg.evoEpochRegistry}).";
      }
    ];

    users.users.hanzo = {
      isSystemUser = true;
      group = "hanzo";
      home = cfg.dataDir;
      description = "Hanzo SI @ Home service user";
      # video and render grant unprivileged access to /dev/dri/renderD* and /dev/kfd.
      extraGroups = [
        "video"
        "render"
      ];
    };

    users.groups.hanzo = { };

    environment.etc."hanzo/si-at-home.json".text = configJson;

    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0750 hanzo hanzo -"
      "d ${cfg.dataDir}/bin 0750 hanzo hanzo -"
      "d ${cfg.dataDir}/models 0750 hanzo hanzo -"
    ];

    # Separate root oneshot for sysfs GPU power capping so the main AI daemon
    # never holds CAP_SYS_ADMIN or writable /sys access.
    systemd.services.hanzo-si-at-home-powercap = lib.mkIf (cfg.powerLimitWatts != null) {
      description = "Apply Hanzo SI @ Home GPU power cap (${toString cfg.powerLimitWatts}W)";
      before = [ "hanzo-si-at-home.service" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${mkPowerCapScript cfg.powerLimitWatts}";
      };
    };

    systemd.services.hanzo-si-at-home = {
      description = "Hanzo SI @ Home — local private AI and Mainnet AI Coin node";
      after = [
        "network-online.target"
      ]
      ++ lib.optional (cfg.powerLimitWatts != null) "hanzo-si-at-home-powercap.service";
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];

      unitConfig = {
        ConditionACPower = lib.mkIf cfg.onlyWhenOnAC true;
      };

      serviceConfig = {
        Type = "simple";
        User = "hanzo";
        Group = "hanzo";
        SupplementaryGroups = [
          "video"
          "render"
        ];
        WorkingDirectory = cfg.dataDir;
        StateDirectory = "hanzo";
        StateDirectoryMode = "0750";
        CacheDirectory = "hanzo";
        RuntimeDirectory = "hanzo";

        # Runtime credential delivery keeps walletAddressFile out of /nix/store
        # and out of /proc/<pid>/cmdline.
        LoadCredential = lib.mkIf (
          cfg.walletAddressFile != null
        ) "wallet-address:${toString cfg.walletAddressFile}";

        ExecStart = "${startScript}";

        Restart = "on-failure";
        RestartSec = "5s";

        # SIGTERM first to hanzod so it drains active work and tears down its
        # hanzo-engine child cleanly, releasing VRAM before exit.
        KillSignal = "SIGTERM";
        KillMode = "mixed";
        TimeoutStopSec = "30s";

        # Hardening: unprivileged, read-only root, zero capabilities.
        # PrivateDevices and MemoryDenyWriteExecute remain false because GPU
        # render nodes (/dev/dri/*, /dev/kfd, /dev/nvidia*) and Vulkan/RADV
        # shader JIT compilers require device access and W+X mappings.
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        AmbientCapabilities = "";
        PrivateTmp = true;
        PrivateDevices = false;
        ProtectSystem = "strict";
        ProtectHome = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        ProtectClock = true;
        ProtectHostname = true;
        RestrictSUIDSGID = true;
        RestrictRealtime = true;
        RestrictNamespaces = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = false;
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        ReadWritePaths = [ cfg.dataDir ];
        UMask = "0077";
      };
    };

    # Event-driven AC mains transitions for handhelds/laptops: start on plug-in,
    # clean SIGTERM teardown on unplug — zero polling loops.
    services.udev.extraRules = lib.mkIf cfg.onlyWhenOnAC ''
      SUBSYSTEM=="power_supply", ATTR{type}=="Mains", ATTR{online}=="1", RUN+="${pkgs.systemd}/bin/systemctl start --no-block hanzo-si-at-home.service"
      SUBSYSTEM=="power_supply", ATTR{type}=="Mains", ATTR{online}=="0", RUN+="${pkgs.systemd}/bin/systemctl stop --no-block hanzo-si-at-home.service"
    '';

    # Outbound-only by default: firewall stays enabled and zero inbound ports
    # are opened for SI @ Home.
    networking.firewall.enable = lib.mkDefault true;
  };
}
