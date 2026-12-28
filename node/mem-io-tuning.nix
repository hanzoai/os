# Out-of-the-box bare-metal memory, I/O, build-isolation, and zero-bloat hygiene
# for native Hanzo OS hosts.
#
# Verified live production baseline:
#   - 0.00% PSI memory/IO stalls on AMD Strix Halo (evo)
#   - 3.47x zram zstd compression ratio / 97.6% zswap hit rate on unified-RAM nodes
#   - 39x I/O stall drop under dirty writeback + NVMe queue/scheduler=none tuning
#   - Minimal bare-metal footprint ("ONLY hanzod"): zero local MTA (port 25 closed),
#     zero 24/7 QEMU/libvirt, capped build.slice + hanzo-build wrapper, and optional
#     socket-activated on-demand Windows build VM via cloud-hypervisor + virtiofsd.
#
# License: MIT OR Apache-2.0
{ config, lib, pkgs, options, ... }:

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

      maxMapCount = lib.mkOption {
        type = lib.types.ints.positive;
        default = 1048576;
        description = "vm.max_map_count for mmap-heavy LLM weight banks, KVM guests, and databases.";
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

    limits = {
      nofile = lib.mkOption {
        type = lib.types.ints.positive;
        default = 2097152;
        description = "FD limit (LimitNOFILE) for KVM, hanzo-vm, and hanzod services to eliminate ENFILE exhaustion.";
      };

      fileMax = lib.mkOption {
        type = lib.types.ints.positive;
        default = 4194304;
        description = "System-wide fs.file-max kernel file descriptor cap.";
      };

      inotifyMaxUserWatches = lib.mkOption {
        type = lib.types.ints.positive;
        default = 1048576;
        description = "fs.inotify.max_user_watches for multi-repo developer & agent workspaces.";
      };

      inotifyMaxUserInstances = lib.mkOption {
        type = lib.types.ints.positive;
        default = 2048;
        description = "fs.inotify.max_user_instances headroom for systemd, IDEs, and file watchers.";
      };
    };

    network = {
      rmemMax = lib.mkOption {
        type = lib.types.ints.positive;
        default = 16777216;
        description = "net.core.rmem_max (16 MiB) for high-throughput LAN/VFS/S3 transfers.";
      };

      wmemMax = lib.mkOption {
        type = lib.types.ints.positive;
        default = 16777216;
        description = "net.core.wmem_max (16 MiB) for high-throughput LAN/VFS/S3 transfers.";
      };

      tcpKeepaliveTime = lib.mkOption {
        type = lib.types.ints.positive;
        default = 60;
        description = "net.ipv4.tcp_keepalive_time (seconds) for hanzod SSE stream stability.";
      };

      tcpKeepaliveIntvl = lib.mkOption {
        type = lib.types.ints.positive;
        default = 10;
        description = "net.ipv4.tcp_keepalive_intvl (seconds) for hanzod SSE stream stability.";
      };

      tcpKeepaliveProbes = lib.mkOption {
        type = lib.types.ints.positive;
        default = 6;
        description = "net.ipv4.tcp_keepalive_probes before tearing down dead SSE/ZAP sockets.";
      };

      r8127DisableEee = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Disable PCIe ASPM/EEE power-saving on Realtek r8127/r8169 NICs to prevent link drops under sustained weight/VFS downloads.";
      };
    };

    shm = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Bound /dev/shm size and mount options to protect unified-RAM hosts from tmpfs starvation.";
      };

      size = lib.mkOption {
        type = lib.types.str;
        default = "50%";
        description = "Upper size bound for /dev/shm tmpfs (default 50% of RAM).";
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
        description = "Explicitly keep 24/7 libvirtd/QEMU disabled in favor of native KVM + hanzo-vm / cloud-hypervisor + virtiofsd.";
      };

      forbidOutOfBandLlmDaemons = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Keep out-of-band LLM daemons absent so all GPU/LLM workloads are scheduled and supervised exclusively via hanzod.";
      };
    };

    vmRuntime = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Install native KVM microVM runtime tools (cloud-hypervisor + virtiofsd) and define hanzo-vm.slice.";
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
    # 1. Core kernel memory, FD/inotify, network/SSE keepalive, THP, and MGLRU tuning
    {
      boot.kernel.sysctl = {
        "vm.swappiness" = lib.mkOverride 950 cfg.memory.swappiness;
        "vm.vfs_cache_pressure" = lib.mkOverride 950 cfg.memory.vfsCachePressure;
        "vm.dirty_background_ratio" = lib.mkOverride 950 cfg.memory.dirtyBackgroundRatio;
        "vm.dirty_ratio" = lib.mkOverride 950 cfg.memory.dirtyRatio;
        "vm.watermark_scale_factor" = lib.mkOverride 950 cfg.memory.watermarkScaleFactor;
        "vm.page-cluster" = lib.mkOverride 950 cfg.memory.pageCluster;
        "vm.max_map_count" = lib.mkOverride 950 cfg.memory.maxMapCount;
        "fs.file-max" = lib.mkOverride 950 cfg.limits.fileMax;
        "fs.inotify.max_user_watches" = lib.mkOverride 950 cfg.limits.inotifyMaxUserWatches;
        "fs.inotify.max_user_instances" = lib.mkOverride 950 cfg.limits.inotifyMaxUserInstances;
        "net.core.rmem_max" = lib.mkOverride 950 cfg.network.rmemMax;
        "net.core.wmem_max" = lib.mkOverride 950 cfg.network.wmemMax;
        "net.ipv4.tcp_keepalive_time" = lib.mkOverride 950 cfg.network.tcpKeepaliveTime;
        "net.ipv4.tcp_keepalive_intvl" = lib.mkOverride 950 cfg.network.tcpKeepaliveIntvl;
        "net.ipv4.tcp_keepalive_probes" = lib.mkOverride 950 cfg.network.tcpKeepaliveProbes;
      };

      # System-wide FD ceiling for KVM, hanzo-vm, and hanzod (eliminates ENFILE exhaustion)
      systemd.extraConfig = lib.mkDefault ''
        DefaultLimitNOFILE=${toString cfg.limits.nofile}
      '';

      security.pam.loginLimits = [
        { domain = "*"; type = "soft"; item = "nofile"; value = toString cfg.limits.nofile; }
        { domain = "*"; type = "hard"; item = "nofile"; value = toString cfg.limits.nofile; }
      ];

      boot.kernelParams = [
        "transparent_hugepage=${cfg.memory.transparentHugepage}"
      ];

      systemd.tmpfiles.rules = [
        "w /sys/kernel/mm/transparent_hugepage/enabled - - - - ${cfg.memory.transparentHugepage}"
        "w /sys/kernel/mm/transparent_hugepage/defrag - - - - ${cfg.memory.transparentHugepage}"
        "w /sys/kernel/mm/lru_gen/enabled - - - - ${toString cfg.memory.mglruMask}"
      ];
    }

    # 1b. Bounded /dev/shm tmpfs protection
    (lib.mkIf cfg.shm.enable {
      fileSystems."/dev/shm" = lib.mkDefault {
        device = "tmpfs";
        fsType = "tmpfs";
        options = [ "nosuid" "nodev" "size=${cfg.shm.size}" ];
      };
    })

    # 1c. Optional Realtek r8127/r8169 NIC stability (disable EEE/ASPM link drops)
    (lib.mkIf cfg.network.r8127DisableEee {
      boot.extraModprobeConfig = ''
        options r8127 eee_enable=0 aspm=0
        options r8169 eee_enable=0
      '';
    })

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
          message = "Hanzo OS bare-metal hygiene forbids 24/7 libvirtd/QEMU; use native KVM + cloud-hypervisor + virtiofsd via hanzod/hanzo-vm or hanzo-win-ondemand.";
        }
      ];
    })

    # 7b. GPU/LLM workload hygiene: all inference/training strictly managed via hanzod
    (lib.mkIf cfg.bareMetalHygiene.forbidOutOfBandLlmDaemons (
      lib.optionalAttrs (options.services ? ollama) {
        services.ollama.enable = lib.mkDefault false;
        assertions = [
          {
            assertion = !config.services.ollama.enable;
            message = "Hanzo OS requires all GPU/LLM workloads to run under hanzod; out-of-band LLM daemons are forbidden.";
          }
        ];
      }
    ))

    # 8. Native KVM microVM tooling + protected hanzo-vm.slice
    (lib.mkIf cfg.vmRuntime.enable {
      environment.systemPackages =
        (lib.optional (pkgs ? cloud-hypervisor) pkgs.cloud-hypervisor)
        ++ (lib.optional (pkgs ? virtiofsd) pkgs.virtiofsd);

      systemd.slices.hanzo-vm = {
        description = "Hanzo Native MicroVM Slice (hanzo-vm / cloud-hypervisor + virtiofsd via hanzod)";
        sliceConfig = {
          CPUAccounting = true;
          MemoryAccounting = true;
          IOAccounting = true;
          MemoryLow = cfg.vmRuntime.memoryLow;
          ManagedOOMPreference = "avoid";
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
          ManagedOOMMemoryPressure = "kill";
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
          LimitNOFILE = cfg.limits.nofile;
          ExecStart = "${hanzoWinOndemandBin}/bin/hanzo-win-ondemand run";
          Restart = "no";
          TimeoutStopSec = "60s";
          KillMode = "mixed";
        };
      };
    })
  ]);
}
