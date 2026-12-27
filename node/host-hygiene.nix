# Host hygiene — journald retention bounds, syslog noise filtering, daily
# storage-pressure & disk-GC timer, and bounded Rust target/zccache autoclean.
#
# Converges the verified live fleet settings from hanzo-inc/universe@eaadcd799
# and hanzo-rust-autoclean into a declarative, local-first Hanzo OS system module with
# zero external or cloud dependencies.
{ config, lib, pkgs, ... }:

let
  cfg = config.hanzo.hostHygiene;
  rustAutocleanScript = pkgs.writeShellScript "hanzo-rust-autoclean" (
    builtins.readFile ./scripts/hanzo-rust-autoclean.sh
  );
  diskGcScript = pkgs.writeShellScript "hanzo-disk-gc" ''
    set -u
    if command -v k3s >/dev/null 2>&1; then
      k3s crictl rmi --prune >/dev/null 2>&1 || true
    fi
    pct=$(df --output=pcent / | tail -n1 | tr -dc '0-9')
    avail_gb=$(df -BG --output=avail / | tail -n1 | tr -dc '0-9')
    if [ -n "$pct" ] && [ -n "$avail_gb" ] && { [ "$pct" -ge "${toString cfg.diskGc.alertThresholdPercent}" ] || [ "$avail_gb" -lt "${toString cfg.diskGc.minFreeReserveGiB}" ]; }; then
      logger -t hanzo-disk-gc -p user.warning \
        "root disk warning: ''${pct}% used (''${avail_gb}G free, threshold >=${toString cfg.diskGc.alertThresholdPercent}% or <${toString cfg.diskGc.minFreeReserveGiB}G free)"
    fi
  '';
in
{
  options.hanzo.hostHygiene = {
    enable = lib.mkEnableOption "Hanzo declarative host hygiene (journald bounds, noise filter, disk-GC, Rust autoclean)";

    journald = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enforce bounded systemd-journald disk retention and rate limits.";
      };

      systemMaxUse = lib.mkOption {
        type = lib.types.str;
        default = "200M";
        description = "Hard upper bound for persistent journal storage (SystemMaxUse).";
      };

      runtimeMaxUse = lib.mkOption {
        type = lib.types.str;
        default = "64M";
        description = "Hard upper bound for volatile runtime journal storage in /run (RuntimeMaxUse).";
      };

      maxRetentionSec = lib.mkOption {
        type = lib.types.str;
        default = "7day";
        description = "Maximum retention window for journal files (MaxRetentionSec).";
      };

      rateLimitIntervalSec = lib.mkOption {
        type = lib.types.str;
        default = "30s";
        description = "Journald per-service rate-limit interval.";
      };

      rateLimitBurst = lib.mkOption {
        type = lib.types.int;
        default = 1000;
        description = "Maximum messages permitted per service within rateLimitIntervalSec.";
      };
    };

    noiseFilter = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Install /etc/rsyslog.d/10-hanzo-noise-filter.conf to drop repetitive
          health-check and desktop chatter before writing /var/log/syslog while
          preserving warnings and errors from core services.
        '';
      };

      extraRules = lib.mkOption {
        type = lib.types.lines;
        default = "";
        description = "Additional RainerScript rules appended to 10-hanzo-noise-filter.conf.";
      };
    };

    diskGc = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable daily non-destructive container image prune and root disk threshold alert.";
      };

      onCalendar = lib.mkOption {
        type = lib.types.str;
        default = "daily";
        description = "systemd OnCalendar schedule for hanzo-disk-gc.timer.";
      };

      randomizedDelaySec = lib.mkOption {
        type = lib.types.int;
        default = 1800;
        description = "Jitter window (seconds) to avoid synchronized fleet-wide disk-GC storms.";
      };

      alertThresholdPercent = lib.mkOption {
        type = lib.types.ints.between 50 99;
        default = 95;
        description = "Root filesystem usage percentage that triggers a user.warning syslog alert.";
      };

      minFreeReserveGiB = lib.mkOption {
        type = lib.types.ints.positive;
        default = 50;
        description = "Minimum free root filesystem capacity (GiB) below which a user.warning alert triggers regardless of percentage.";
      };
    };

    rustAutoclean = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable bounded Rust target/ and zccache autoclean timer.";
      };

      user = lib.mkOption {
        type = lib.types.str;
        default = "hanzo";
        description = "User account whose worktrees, cargo cache, and zccache store are cleaned.";
      };

      budgetGb = lib.mkOption {
        type = lib.types.ints.positive;
        default = 20;
        description = "Maximum total GiB retained across inactive Rust target/ directories.";
      };

      maxAgeHours = lib.mkOption {
        type = lib.types.ints.positive;
        default = 48;
        description = "Evict inactive Rust target/ directories older than this many hours.";
      };

      cargoCacheMaxDays = lib.mkOption {
        type = lib.types.ints.positive;
        default = 14;
        description = "Evict cached .crate archives in ~/.cargo/registry/cache older than this many days.";
      };

      onBootSec = lib.mkOption {
        type = lib.types.str;
        default = "10min";
        description = "Initial delay after boot before running hanzo-rust-autoclean.";
      };

      onUnitActiveSec = lib.mkOption {
        type = lib.types.str;
        default = "6h";
        description = "Recurring interval between hanzo-rust-autoclean runs.";
      };
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    (lib.mkIf cfg.journald.enable {
      services.journald.extraConfig = ''
        SystemMaxUse=${cfg.journald.systemMaxUse}
        RuntimeMaxUse=${cfg.journald.runtimeMaxUse}
        MaxRetentionSec=${cfg.journald.maxRetentionSec}
        RateLimitIntervalSec=${cfg.journald.rateLimitIntervalSec}
        RateLimitBurst=${toString cfg.journald.rateLimitBurst}
      '';
    })

    (lib.mkIf cfg.noiseFilter.enable {
      environment.etc."rsyslog.d/10-hanzo-noise-filter.conf".text = ''
        # Suppress repetitive health-check and desktop chatter before writing /var/log/syslog.
        # Warnings and errors from core services remain intact.
        if ($programname == "hanzo-status" and ($msg contains "\"path\":\"/health\"" or $msg contains "[watchdog.executeEndpoint]")) then stop
        if ($programname == "chatgpt.desktop") then stop
        if ($programname == "k3s" and ($msg contains "stats.go:" or $msg contains "Error getting keys")) then stop
        if ($programname == "bash" and ($msg contains "attempt_" or $msg contains "\"detail\": null")) then stop
        if ($programname == "kernel" and $msg contains "[UFW BLOCK]" and $msg contains "fe80:") then stop
        ${cfg.noiseFilter.extraRules}
      '';
    })

    (lib.mkIf cfg.diskGc.enable {
      systemd.services.hanzo-disk-gc = {
        description = "Hanzo Non-Destructive Unused Image Prune and Root Disk Threshold Alert";
        after = [ "local-fs.target" ];
        wants = [ "local-fs.target" ];
        path = with pkgs; [ coreutils util-linux ];
        serviceConfig = {
          Type = "oneshot";
          Nice = 19;
          IOSchedulingClass = "idle";
          ExecStart = "${diskGcScript}";
        };
      };

      systemd.timers.hanzo-disk-gc = {
        description = "Daily Hanzo Container Image Prune and Disk Alert";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = cfg.diskGc.onCalendar;
          RandomizedDelaySec = cfg.diskGc.randomizedDelaySec;
          Persistent = true;
        };
      };
    })

    (lib.mkIf cfg.rustAutoclean.enable {
      systemd.services.hanzo-rust-autoclean = {
        description = "Hanzo Rust target/ & zccache Bounded Autoclean";
        after = [ "local-fs.target" ];
        unitConfig.ConditionPathExists = "/home/${cfg.rustAutoclean.user}";
        path = with pkgs; [ bash coreutils findutils gawk gnugrep procps ];
        environment = {
          RUST_TARGET_BUDGET_GB = toString cfg.rustAutoclean.budgetGb;
          RUST_TARGET_MAX_AGE_HOURS = toString cfg.rustAutoclean.maxAgeHours;
          CARGO_CACHE_MAX_DAYS = toString cfg.rustAutoclean.cargoCacheMaxDays;
        };
        serviceConfig = {
          Type = "oneshot";
          User = cfg.rustAutoclean.user;
          Nice = 19;
          IOSchedulingClass = "idle";
          ExecStart = "${rustAutocleanScript}";
        };
      };

      systemd.timers.hanzo-rust-autoclean = {
        description = "Run Hanzo Rust Autoclean periodically";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = cfg.rustAutoclean.onBootSec;
          OnUnitActiveSec = cfg.rustAutoclean.onUnitActiveSec;
          RandomizedDelaySec = 600;
          Persistent = true;
        };
      };
    })
  ]);
}
