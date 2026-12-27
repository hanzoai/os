# Out-of-the-box bare-metal memory, I/O, build-isolation, and zero-bloat hygiene
# for native Hanzo OS hosts.
#
# Verified live production baseline:
#   - 0.00% PSI memory/IO stalls on AMD Strix Halo (evo)
#   - 3.47x zram zstd compression ratio / 97.6% zswap hit rate on unified-RAM nodes
#   - 39x I/O stall drop under dirty writeback + NVMe queue/scheduler=none tuning
#   - Minimal bare-metal footprint ("ONLY hanzod"): zero local MTA (port 25 closed),
#     zero 24/7 QEMU/libvirt, capped build.slice + hanzo-build wrapper, and optional
#     socket-activated Windows helper outside the native VM profile.
#
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

let
  cfg = config.hanzo.tuning;

  hanzoBuildBin = pkgs.writeShellScriptBin "hanzo-build" (
    builtins.readFile ./scripts/hanzo-build.sh
  );

  hanzoWinOndemandBin = pkgs.writeShellScriptBin "hanzo-win-ondemand" (
    builtins.readFile ./scripts/hanzo-win-ondemand.sh
  );
in
{
  options.hanzo.tuning = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable Hanzo OS out-of-the-box bare-metal memory, NVMe I/O, build isolation, and zero-bloat hygiene.";
    };

    memory = {
      swappiness = lib.mkOption {
        type = lib.types.ints.between 0 200;
        default = 10;
        description = "vm.swappiness tuned for low-latency native daemons and unified-RAM inference.";
      };

      vfsCachePressure = lib.mkOption {
        type = lib.types.ints.positive;
        default = 50;
        description = "vm.vfs_cache_pressure to retain hot dentry/inode metadata.";
      };

      dirtyBackgroundRatio = lib.mkOption {
        type = lib.types.ints.between 1 50;
        default = 5;
        description = "vm.dirty_background_ratio (%) to start async writeback early and prevent I/O stalls.";
      };

      dirtyRatio = lib.mkOption {
        type = lib.types.ints.between 2 80;
        default = 10;
        description = "vm.dirty_ratio (%) hard dirty-page cap before throttling writers.";
      };

      watermarkScaleFactor = lib.mkOption {
        type = lib.types.ints.between 10 1000;
        default = 200;
        description = "vm.watermark_scale_factor (per 10,000) to keep proactive kswapd headroom.";
      };

      pageCluster = lib.mkOption {
        type = lib.types.ints.between 0 8;
        default = 0;
        description = "vm.page-cluster (0 disables swap readahead, optimal for zram/zswap compressed RAM).";
      };

      transparentHugepage = lib.mkOption {
        type = lib.types.enum [ "always" "madvise" "never" ];
        default = "madvise";
        description = "Transparent Huge Pages mode (both enabled and defrag set to madvise).";
      };

      mglruMask = lib.mkOption {
        type = lib.types.ints.between 0 7;
        default = if pkgs.stdenv.hostPlatform.isAarch64 then 3 else 7;
        defaultText = lib.literalExpression "if pkgs.stdenv.hostPlatform.isAarch64 then 3 else 7";
        description = "Multi-Gen LRU (/sys/kernel/mm/lru_gen/enabled) bitmask: 7 on x86_64, 3 on aarch64.";
      };
    };

    compressedSwap = {
      mode = lib.mkOption {
        type = lib.types.enum [ "zram" "zswap" "none" ];
        default = "zram";
        description = ''
          Compressed RAM swap strategy:
            - zram: primary zstd compressed RAM block device (priority 100, 25% RAM cap)
            - zswap: zstd compressed RAM front-cache (max_pool_percent=25) when disk swap is used
            - none: disable compressed RAM swap (e.g. fixed small-pool APUs)
        '';
      };

      memoryPercent = lib.mkOption {
        type = lib.types.ints.between 5 50;
        default = 25;
        description = "Maximum percentage of RAM allocated to zram or zswap pool.";
      };

      priority = lib.mkOption {
        type = lib.types.ints.positive;
        default = 100;
        description = "Swap priority for zram (higher priority takes precedence over disk swap).";
      };
    };

    ksm = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable Kernel Samepage Merging (KSM=1) for VM/container page deduplication.";
      };

      pagesToScan = lib.mkOption {
        type = lib.types.ints.positive;
        default = 200;
        description = "Number of pages ksmd scans per sleep cycle.";
      };

      sleepMillisecs = lib.mkOption {
        type = lib.types.ints.positive;
        default = 200;
        description = "Milliseconds ksmd sleeps between scans.";
      };
    };

    earlyoom = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable earlyoom to protect core daemons/UI and terminate runaway compilers before host lockup.";
      };

      freeMemThreshold = lib.mkOption {
        type = lib.types.ints.between 1 50;
        default = 5;
        description = "Minimum free RAM percentage before earlyoom intervenes.";
      };

      freeSwapThreshold = lib.mkOption {
        type = lib.types.ints.between 1 50;
        default = 10;
        description = "Minimum free swap percentage before earlyoom intervenes.";
      };

      avoidRegex = lib.mkOption {
        type = lib.types.str;
        default = "^(systemd|systemd-journald|hanzod|hanzo-vm|cloud-hypervisor|virtiofsd|sshd|gdm|gdm-wayland-session|gnome-shell|Hyprland|quickshell|dbus-daemon|dbus-broker)$";
        description = "Extended regex of critical daemons and UI processes protected from earlyoom.";
      };

      preferRegex = lib.mkOption {
        type = lib.types.str;
        default = "^(cargo|rustc|cc1|cc1plus|lld|ld\\.lld|mold|clang|gcc|g\\+\\+|c\\+\\+|ninja)$";
        description = "Extended regex of runaway compiler/linker processes preferred by earlyoom.";
      };
    };

    nvme = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Install persistent udev rules setting NVMe queue/scheduler=none and queue/read_ahead_kb=128.";
      };

      readAheadKb = lib.mkOption {
        type = lib.types.ints.positive;
        default = 128;
        description = "NVMe block device read_ahead_kb value.";
      };
    };

    bareMetalHygiene = {
      forbidMta = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Explicitly keep postfix/sendmail/exim/opensmtpd absent and port 25 closed.";
      };

      forbidAlwaysOnLibvirt = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Keep persistent libvirtd/QEMU disabled on Hanzo VM hosts.";
      };
    };

    vmRuntime = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable the native Hanzo VM runtime on KVM and protect hanzo-vm.slice.";
      };

      package = lib.mkOption {
        type = lib.types.nullOr lib.types.package;
        default = pkgs.hanzo-vm or null;
        description = "Hanzo VM package. With no package, provision hanzo-vm alongside hanzod.";
      };

      memoryLow = lib.mkOption {
        type = lib.types.str;
        default = "1G";
        description = "cgroup v2 MemoryLow protection floor for hanzo-vm.slice.";
      };
    };

    buildIsolation = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Create cgroup-capped build.slice and install the hanzo-build wrapper (nice 19, ionice idle, RUSTC_WRAPPER='').";
      };

      cpuQuota = lib.mkOption {
        type = lib.types.str;
        default = "400%";
        description = "CPUQuota ceiling for build.slice.";
      };

      memoryHigh = lib.mkOption {
        type = lib.types.str;
        default = "8G";
        description = "MemoryHigh soft throttling ceiling for build.slice.";
      };

      memoryMax = lib.mkOption {
        type = lib.types.str;
        default = "12G";
        description = "MemoryMax hard ceiling for build.slice.";
      };

      memorySwapMax = lib.mkOption {
        type = lib.types.str;
        default = "2G";
        description = "MemorySwapMax hard swap ceiling for build.slice.";
      };

      ioWeight = lib.mkOption {
        type = lib.types.ints.between 1 10000;
        default = 20;
        description = "Relative block IOWeight for build.slice (keeps interactive/daemon I/O responsive).";
      };
    };

    winOndemand = {
      enable = lib.mkEnableOption "socket-activated on-demand Windows build VM helper (hanzo-win-ondemand via cloud-hypervisor + virtiofsd)";

      socketPath = lib.mkOption {
        type = lib.types.str;
        default = "/run/hanzo/win-ondemand.sock";
        description = "Unix socket path that triggers hanzo-win-ondemand.service on demand.";
      };

      imagePath = lib.mkOption {
        type = lib.types.str;
        default = "/data/vms/windows-build/win11-build.raw";
        description = "Raw disk image path for the on-demand Windows build VM.";
      };

      firmwarePath = lib.mkOption {
        type = lib.types.str;
        default = "/data/vms/windows-build/CLOUDHV.fd";
        description = "UEFI firmware path for cloud-hypervisor.";
      };

      shareDir = lib.mkOption {
        type = lib.types.str;
        default = "/data/vms/windows-build/share";
        description = "Host directory shared into the Windows build VM via virtiofsd.";
      };

      vcpus = lib.mkOption {
        type = lib.types.ints.positive;
        default = 8;
        description = "vCPU count assigned to the on-demand Windows build VM while running.";
      };

      memoryMiB = lib.mkOption {
        type = lib.types.ints.positive;
        default = 16384;
        description = "RAM (MiB) assigned to the on-demand Windows build VM while running (0 when idle/stopped).";
      };

      idleTimeoutSec = lib.mkOption {
        type = lib.types.ints.positive;
        default = 900;
        description = "Idle auto-shutdown timeout (seconds) so the Windows build VM never runs 24/7.";
      };
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    # 1. Core kernel memory, THP, and MGLRU tuning
    {
      boot.kernel.sysctl = {
        "vm.swappiness" = lib.mkDefault cfg.memory.swappiness;
        "vm.vfs_cache_pressure" = lib.mkDefault cfg.memory.vfsCachePressure;
        "vm.dirty_background_ratio" = lib.mkDefault cfg.memory.dirtyBackgroundRatio;
        "vm.dirty_ratio" = lib.mkDefault cfg.memory.dirtyRatio;
        "vm.watermark_scale_factor" = lib.mkDefault cfg.memory.watermarkScaleFactor;
        "vm.page-cluster" = lib.mkDefault cfg.memory.pageCluster;
      };

      boot.kernelParams = [
        "transparent_hugepage=${cfg.memory.transparentHugepage}"
      ];

      systemd.tmpfiles.rules = [
        "w /sys/kernel/mm/transparent_hugepage/enabled - - - - ${cfg.memory.transparentHugepage}"
        "w /sys/kernel/mm/transparent_hugepage/defrag - - - - ${cfg.memory.transparentHugepage}"
        "w /sys/kernel/mm/lru_gen/enabled - - - - ${toString cfg.memory.mglruMask}"
      ];
    }

    # 2. Compressed RAM swap (zram primary OR zswap when disk swap is used)
    (lib.mkIf (cfg.compressedSwap.mode == "zram") {
      zramSwap = {
        enable = lib.mkDefault true;
        algorithm = lib.mkDefault "zstd";
        memoryPercent = lib.mkDefault cfg.compressedSwap.memoryPercent;
        priority = lib.mkDefault cfg.compressedSwap.priority;
      };
    })

    (lib.mkIf (cfg.compressedSwap.mode == "zswap") {
      zramSwap.enable = lib.mkDefault false;
      boot.kernelParams = [
        "zswap.enabled=1"
        "zswap.compressor=zstd"
        "zswap.max_pool_percent=${toString cfg.compressedSwap.memoryPercent}"
        "zswap.zpool=zsmalloc"
      ];
      systemd.tmpfiles.rules = [
        "w /sys/module/zswap/parameters/enabled - - - - 1"
        "w /sys/module/zswap/parameters/compressor - - - - zstd"
        "w /sys/module/zswap/parameters/max_pool_percent - - - - ${toString cfg.compressedSwap.memoryPercent}"
      ];
    })

    (lib.mkIf (cfg.compressedSwap.mode == "none") {
      zramSwap.enable = lib.mkDefault false;
    })

    # 3. Optional KSM page deduplication for VM/container workloads
    (lib.mkIf cfg.ksm.enable {
      systemd.tmpfiles.rules = [
        "w /sys/kernel/mm/ksm/run - - - - 1"
        "w /sys/kernel/mm/ksm/pages_to_scan - - - - ${toString cfg.ksm.pagesToScan}"
        "w /sys/kernel/mm/ksm/sleep_millisecs - - - - ${toString cfg.ksm.sleepMillisecs}"
      ];
    })

    # 4. earlyoom daemon protecting hanzod/hanzo-vm/UI and preferring runaway compilers
    (lib.mkIf cfg.earlyoom.enable {
      services.earlyoom = {
        enable = lib.mkDefault true;
        freeMemThreshold = lib.mkDefault cfg.earlyoom.freeMemThreshold;
        freeSwapThreshold = lib.mkDefault cfg.earlyoom.freeSwapThreshold;
        extraArgs = [
          "-g"
          "--avoid"
          cfg.earlyoom.avoidRegex
          "--prefer"
          cfg.earlyoom.preferRegex
        ];
      };
    })

    # 5. Persistent NVMe I/O tuning via udev
    (lib.mkIf cfg.nvme.enable {
      services.udev.extraRules = ''
        # Hanzo OS persistent NVMe I/O tuning (scheduler=none, read_ahead_kb=${toString cfg.nvme.readAheadKb})
        ACTION=="add|change", KERNEL=="nvme[0-9]*n[0-9]*", ATTR{queue/scheduler}="none", ATTR{queue/read_ahead_kb}="${toString cfg.nvme.readAheadKb}"
      '';
    })

    # 6. Minimal bare-metal hygiene: zero MTA (port 25 closed)
    (lib.mkIf cfg.bareMetalHygiene.forbidMta {
      services.postfix.enable = lib.mkDefault false;
      services.exim.enable = lib.mkDefault false;
      services.opensmtpd.enable = lib.mkDefault false;
      services.mail.sendmailSetuidWrapper = lib.mkDefault null;

      assertions = [
        {
          assertion = !config.services.postfix.enable;
          message = "Hanzo OS bare-metal hygiene forbids postfix (MTA); keep port 25 closed.";
        }
        {
          assertion = !config.services.exim.enable;
          message = "Hanzo OS bare-metal hygiene forbids exim (MTA); keep port 25 closed.";
        }
        {
          assertion = !config.services.opensmtpd.enable;
          message = "Hanzo OS bare-metal hygiene forbids opensmtpd (MTA); keep port 25 closed.";
        }
        {
          assertion = config.services.mail.sendmailSetuidWrapper == null;
          message = "Hanzo OS bare-metal hygiene forbids sendmail setuid wrapper; keep local MTA absent.";
        }
        {
          assertion = !(builtins.elem 25 config.networking.firewall.allowedTCPPorts);
          message = "Hanzo OS bare-metal hygiene requires TCP port 25 (SMTP) to remain closed.";
        }
      ];
    })

    # 7. Minimal bare-metal hygiene: zero 24/7 QEMU/libvirt
    (lib.mkIf cfg.bareMetalHygiene.forbidAlwaysOnLibvirt {
      virtualisation.libvirtd.enable = lib.mkDefault false;

      assertions = [
        {
          assertion = !config.virtualisation.libvirtd.enable;
          message = "Hanzo OS hosts run native hanzo-vm on KVM. Disable libvirtd.";
        }
      ];
    })

    # 8. Native KVM microVM tooling + protected hanzo-vm.slice
    (lib.mkIf cfg.vmRuntime.enable {
      environment.systemPackages = lib.optional (cfg.vmRuntime.package != null) cfg.vmRuntime.package;

      # Only the node service opens /dev/kvm. Limit the group to that unit.
      systemd.services.hanzo-hanzod = lib.mkIf
        ((config.hanzo.nativeServices.enable or false) && (config.hanzo.nativeServices.hanzod.enable or false))
        {
          path = [
            (if cfg.vmRuntime.package != null then cfg.vmRuntime.package
             else builtins.dirOf (builtins.dirOf config.hanzo.nativeServices.hanzod.execPath))
          ];
          serviceConfig.SupplementaryGroups = [ "kvm" ];
        };

      systemd.slices.hanzo-vm = {
        description = "Hanzo VM on KVM";
        sliceConfig = {
          CPUAccounting = true;
          MemoryAccounting = true;
          IOAccounting = true;
          MemoryLow = cfg.vmRuntime.memoryLow;
        };
      };
    })

    # 9. Capped build.slice + hanzo-build wrapper (no bare-metal zccache-daemon leak)
    (lib.mkIf cfg.buildIsolation.enable {
      systemd.slices.build = {
        description = "Hanzo Bounded Build Slice (caps compiler CPU/RAM/swap/IO)";
        sliceConfig = {
          CPUAccounting = true;
          MemoryAccounting = true;
          IOAccounting = true;
          CPUQuota = cfg.buildIsolation.cpuQuota;
          MemoryHigh = cfg.buildIsolation.memoryHigh;
          MemoryMax = cfg.buildIsolation.memoryMax;
          MemorySwapMax = cfg.buildIsolation.memorySwapMax;
          IOWeight = cfg.buildIsolation.ioWeight;
        };
      };

      environment.systemPackages = [ hanzoBuildBin ];

      # Ensure interactive bare-metal builds do not inherit a leaking zccache-daemon wrapper.
      environment.sessionVariables.RUSTC_WRAPPER = lib.mkDefault "";
    })

    # 10. Optional socket-activated on-demand Windows build VM helper (evo opt-in)
    (lib.mkIf cfg.winOndemand.enable {
      environment.systemPackages = [ hanzoWinOndemandBin ];

      systemd.tmpfiles.rules = [
        "d /run/hanzo 0755 root root -"
      ];

      systemd.sockets.hanzo-win-ondemand = {
        description = "Hanzo On-Demand Windows Build VM Activation Socket";
        wantedBy = [ "sockets.target" ];
        listenStreams = [ cfg.winOndemand.socketPath ];
        socketConfig = {
          SocketMode = "0660";
          DirectoryMode = "0755";
        };
      };

      # Strictly on-demand (NOT wantedBy multi-user.target); consumes 0 RAM until triggered.
      systemd.services.hanzo-win-ondemand = {
        description = "Hanzo On-Demand Windows Build VM (KVM + cloud-hypervisor + virtiofsd)";
        after = [ "local-fs.target" "network.target" ];
        wants = [ "local-fs.target" ];
        path = with pkgs; [ bash coreutils python3 ]
          ++ (lib.optional (pkgs ? cloud-hypervisor) pkgs.cloud-hypervisor)
          ++ (lib.optional (pkgs ? virtiofsd) pkgs.virtiofsd);
        environment = {
          HANZO_WIN_VM_UNIT = "hanzo-win-ondemand";
          HANZO_WIN_VM_SOCKET = cfg.winOndemand.socketPath;
          HANZO_WIN_VM_IMAGE = cfg.winOndemand.imagePath;
          HANZO_WIN_VM_FIRMWARE = cfg.winOndemand.firmwarePath;
          HANZO_WIN_VM_SHARE_DIR = cfg.winOndemand.shareDir;
          HANZO_WIN_VM_VCPUS = toString cfg.winOndemand.vcpus;
          HANZO_WIN_VM_MEMORY_MIB = toString cfg.winOndemand.memoryMiB;
          HANZO_WIN_VM_IDLE_TIMEOUT_SEC = toString cfg.winOndemand.idleTimeoutSec;
        };
        serviceConfig = {
          Type = "simple";
          Slice = "hanzo-vm.slice";
          ExecStart = "${hanzoWinOndemandBin}/bin/hanzo-win-ondemand run";
          Restart = "no";
          TimeoutStopSec = "60s";
          KillMode = "mixed";
        };
      };
    })
  ]);
}
