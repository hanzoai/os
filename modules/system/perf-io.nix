# modules/system/perf-io.nix — Native Hanzo OS SOTA I/O, Memory, Pure-PQ Network,
# Git, Compile/Build Turbo Tuning, and Unified hanzo-vfs Mounting.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

let
  cfg = config.hanzo.perfIo;
  vfsCfg = config.hanzo.vfs;

  volumeType = lib.types.submodule {
    options = {
      name = lib.mkOption {
        type = lib.types.str;
        description = "Logical VFS volume identifier.";
      };
      mountPoint = lib.mkOption {
        type = lib.types.str;
        description = "Absolute local mount point for the VFS volume.";
      };
      remotePath = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Remote object prefix served by the Pure-PQ ZAP storage tier.";
      };
      readOnly = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Mount the VFS volume read-only.";
      };
    };
  };

  nvmeMountType = lib.types.submodule {
    options = {
      device = lib.mkOption {
        type = lib.types.str;
        description = "Block device path or /dev/disk/by-label/... for this local NVMe scratch/journal tier.";
      };
      fsType = lib.mkOption {
        type = lib.types.str;
        default = "ext4";
        description = "Filesystem type for the local NVMe mount.";
      };
      extraOptions = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ "nofail" "x-systemd.device-timeout=5s" ];
        description = "Additional mount options appended to noatime, nodiratime, lazytime.";
      };
    };
  };

  gitconfigText = ''
    # Managed declaratively by Hanzo OS (hanzo.perfIo.git).
    [core]
    	fsmonitor = true
    	untrackedCache = true
    	commitGraph = true
    	preloadIndex = true
    [feature]
    	manyFiles = true
    [gc]
    	writeCommitGraph = true
    [pack]
    	threads = 0
    [index]
    	threads = 0
    [fetch]
    	parallel = ${toString cfg.git.fetchParallel}
    [protocol]
    	version = 2
    [http]
    	version = HTTP/2
  '';

  buildProfileScript = ''
    # Managed declaratively by Hanzo OS (hanzo.perfIo.build).
    # Parallel linkers (mold/lld), unified /var/cache/hanzo-vfs caches, sccache over Pure-PQ .zt,
    # and RAM-backed /run/hanzo-build scratch for zero-fsync intermediate artifacts.
    export HANZO_BUILD_LINKER="${cfg.build.linker}"
    export HANZO_BUILD_TMPDIR="${cfg.build.tmpfsDir}"
    export GOCACHE="''${GOCACHE:-${cfg.build.cacheRoot}/go-build}"
    export GOMODCACHE="''${GOMODCACHE:-${cfg.build.cacheRoot}/go-mod}"
    export CARGO_HOME="''${CARGO_HOME:-${cfg.build.cacheRoot}/cargo}"
    export BUN_INSTALL_CACHE_DIR="''${BUN_INSTALL_CACHE_DIR:-${cfg.build.cacheRoot}/bun}"

    if command -v "${cfg.build.linker}" >/dev/null 2>&1; then
      _hanzo_ld="${cfg.build.linker}"
    elif command -v mold >/dev/null 2>&1; then
      _hanzo_ld="mold"
    elif command -v lld >/dev/null 2>&1; then
      _hanzo_ld="lld"
    else
      _hanzo_ld=""
    fi

    if [ -n "$_hanzo_ld" ]; then
      export LDFLAGS="''${LDFLAGS:+$LDFLAGS }-fuse-ld=$_hanzo_ld"
      export CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_RUSTFLAGS="''${CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_RUSTFLAGS:-"-C link-arg=-fuse-ld=$_hanzo_ld"}"
      export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_RUSTFLAGS="''${CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_RUSTFLAGS:-"-C link-arg=-fuse-ld=$_hanzo_ld"}"
    fi
    unset _hanzo_ld

    ${lib.optionalString cfg.build.sccacheEnable ''
    export SCCACHE_ENDPOINT="${cfg.build.sccacheEndpoint}"
    export SCCACHE_BUCKET="${cfg.build.sccacheBucket}"
    export SCCACHE_DIR="${cfg.build.sccacheDir}"
    export SCCACHE_S3_USE_SSL="true"
    if command -v sccache >/dev/null 2>&1; then
      export RUSTC_WRAPPER="''${RUSTC_WRAPPER:-sccache}"
    fi
    ''}
  '';

  vfsConfigJson = builtins.toJSON {
    endpoint = vfsCfg.endpoint;
    ca_cert = vfsCfg.caCert;
    sslmode = vfsCfg.sslMode;
    cache_dir = vfsCfg.cacheDir;
    journal_dir = vfsCfg.journalDir;
    volumes = map (v: {
      name = v.name;
      mount_point = v.mountPoint;
      remote_path = if v.remotePath != "" then v.remotePath else v.name;
      read_only = v.readOnly;
    }) vfsCfg.volumes;
  };

  vfsVolumeFlags = lib.concatMapStringsSep " " (v:
    let
      remote = if v.remotePath != "" then v.remotePath else v.name;
      mode = if v.readOnly then "ro" else "rw";
    in
    lib.escapeShellArg "--volume=${v.name}:${v.mountPoint}:${remote}:${mode}"
  ) vfsCfg.volumes;
in
{
  options.hanzo.perfIo = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable Hanzo OS SOTA I/O, memory, Pure-PQ network, Git, and compile/build tuning.";
    };

    profile = lib.mkOption {
      type = lib.types.enum [ "build-vfs" "database" ];
      default = "build-vfs";
      description = "I/O tuning profile: build-vfs (1024 KiB sequential read-ahead) or database (128 KiB random read-ahead).";
    };

    block = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable NVMe/virtio-blk udev queue tuning, io_uring, AIO/FD/inotify limits, and NVMe mount defaults.";
      };

      readAheadKb = lib.mkOption {
        type = lib.types.ints.positive;
        default = if cfg.profile == "database" then 128 else 1024;
        defaultText = lib.literalExpression ''if config.hanzo.perfIo.profile == "database" then 128 else 1024'';
        description = "Block queue read_ahead_kb for nvme*n* and vd* devices (1024 sequential build/VFS default, 128 random DB profile).";
      };

      nrRequests = lib.mkOption {
        type = lib.types.ints.positive;
        default = 1024;
        description = "Block queue nr_requests depth for nvme*n* and vd* devices.";
      };

      nomerges = lib.mkOption {
        type = lib.types.ints.between 0 2;
        default = 0;
        description = "Block queue nomerges setting (0 enables full request merging).";
      };

      aioMaxNr = lib.mkOption {
        type = lib.types.ints.positive;
        default = 1048576;
        description = "fs.aio-max-nr kernel asynchronous I/O slot ceiling.";
      };

      fileMax = lib.mkOption {
        type = lib.types.ints.positive;
        default = 2097152;
        description = "fs.file-max system-wide open file descriptor ceiling.";
      };

      inotifyMaxUserWatches = lib.mkOption {
        type = lib.types.ints.positive;
        default = 1048576;
        description = "fs.inotify.max_user_watches for huge monorepos and build/VFS watchers.";
      };

      inotifyMaxUserInstances = lib.mkOption {
        type = lib.types.ints.positive;
        default = 8192;
        description = "fs.inotify.max_user_instances headroom for concurrent watchers and runners.";
      };

      mountOptions = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ "noatime" "nodiratime" "lazytime" ];
        description = "Optimal mount options for local NVMe scratch and VFS journal tiers.";
      };

      localMounts = lib.mkOption {
        type = lib.types.attrsOf nvmeMountType;
        default = { };
        description = "Optional local NVMe scratch/journal filesystem mounts automatically decorated with noatime, nodiratime, lazytime.";
      };
    };

    memory = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable zstd ZRAM, tuned page-cache writeback sysctls, THP madvise, and MGLRU.";
      };

      zramEnable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable zstd compressed RAM swap (zramSwap).";
      };

      zramAlgorithm = lib.mkOption {
        type = lib.types.str;
        default = "zstd";
        description = "Compression algorithm for zramSwap.";
      };

      zramMemoryPercent = lib.mkOption {
        type = lib.types.ints.between 5 100;
        default = 50;
        description = "Maximum percentage of RAM allocated to zramSwap.";
      };

      zramPriority = lib.mkOption {
        type = lib.types.ints.positive;
        default = 100;
        description = "Swap priority for zramSwap.";
      };

      swappiness = lib.mkOption {
        type = lib.types.ints.between 0 200;
        default = 10;
        description = "vm.swappiness kernel parameter.";
      };

      vfsCachePressure = lib.mkOption {
        type = lib.types.ints.positive;
        default = 50;
        description = "vm.vfs_cache_pressure kernel parameter.";
      };

      dirtyBackgroundRatio = lib.mkOption {
        type = lib.types.ints.between 1 50;
        default = 5;
        description = "vm.dirty_background_ratio kernel parameter (%).";
      };

      dirtyRatio = lib.mkOption {
        type = lib.types.ints.between 2 80;
        default = 20;
        description = "vm.dirty_ratio kernel parameter (%).";
      };

      dirtyExpireCentisecs = lib.mkOption {
        type = lib.types.ints.positive;
        default = 1500;
        description = "vm.dirty_expire_centisecs (15s) before dirty pages qualify for writeback.";
      };

      dirtyWritebackCentisecs = lib.mkOption {
        type = lib.types.ints.positive;
        default = 300;
        description = "vm.dirty_writeback_centisecs (3s) periodic pdflush wake interval.";
      };

      maxMapCount = lib.mkOption {
        type = lib.types.ints.positive;
        default = 1048576;
        description = "vm.max_map_count for mmap-heavy VFS, linkers, LLMs, and VMs.";
      };

      transparentHugepage = lib.mkOption {
        type = lib.types.enum [ "always" "madvise" "never" ];
        default = "madvise";
        description = "Transparent Huge Pages mode.";
      };

      mglruEnabled = lib.mkOption {
        type = lib.types.ints.between 0 7;
        default = 7;
        description = "Multi-Gen LRU (/sys/kernel/mm/lru_gen/enabled) bitmask.";
      };
    };

    network = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable BBR, FQ pacing, TFO, and 64 MiB socket buffers for Pure-PQ mesh throughput.";
      };

      defaultQdisc = lib.mkOption {
        type = lib.types.str;
        default = "fq";
        description = "net.core.default_qdisc pacing discipline.";
      };

      tcpCongestionControl = lib.mkOption {
        type = lib.types.str;
        default = "bbr";
        description = "net.ipv4.tcp_congestion_control algorithm.";
      };

      tcpFastopen = lib.mkOption {
        type = lib.types.ints.between 0 3;
        default = 3;
        description = "net.ipv4.tcp_fastopen client+server bitmask.";
      };

      tcpTwReuse = lib.mkOption {
        type = lib.types.ints.between 0 2;
        default = 1;
        description = "net.ipv4.tcp_tw_reuse socket reuse policy.";
      };

      somaxconn = lib.mkOption {
        type = lib.types.ints.positive;
        default = 65535;
        description = "net.core.somaxconn listen backlog limit.";
      };

      netdevMaxBacklog = lib.mkOption {
        type = lib.types.ints.positive;
        default = 32768;
        description = "net.core.netdev_max_backlog RX packet queue limit.";
      };

      rmemMax = lib.mkOption {
        type = lib.types.ints.positive;
        default = 67108864;
        description = "net.core.rmem_max (64 MiB) receive socket buffer cap.";
      };

      wmemMax = lib.mkOption {
        type = lib.types.ints.positive;
        default = 67108864;
        description = "net.core.wmem_max (64 MiB) send socket buffer cap.";
      };

      tcpRmem = lib.mkOption {
        type = lib.types.str;
        default = "4096 131072 67108864";
        description = "net.ipv4.tcp_rmem min/default/max autotuning triplet.";
      };

      tcpWmem = lib.mkOption {
        type = lib.types.str;
        default = "4096 131072 67108864";
        description = "net.ipv4.tcp_wmem min/default/max autotuning triplet.";
      };

      nfConntrackMax = lib.mkOption {
        type = lib.types.ints.positive;
        default = 1048576;
        description = "net.netfilter.nf_conntrack_max connection tracking table ceiling.";
      };
    };

    git = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Install tuned system /etc/gitconfig for huge monorepos and rapid CI clones.";
      };

      fetchParallel = lib.mkOption {
        type = lib.types.ints.positive;
        default = 16;
        description = "Git fetch.parallel submodule/remote concurrency.";
      };
    };

    build = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Configure mold/lld parallel linkers, sccache, shared /var/cache/hanzo-vfs caches, and /run/hanzo-build tmpfs.";
      };

      linker = lib.mkOption {
        type = lib.types.enum [ "mold" "lld" ];
        default = "mold";
        description = "Default parallel ELF linker (mold or lld).";
      };

      cacheRoot = lib.mkOption {
        type = lib.types.str;
        default = "/var/cache/hanzo-vfs";
        description = "Root directory for shared GOCACHE, GOMODCACHE, CARGO_HOME, BUN_INSTALL_CACHE_DIR, and sccache.";
      };

      sccacheEnable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Wire sccache against the native Pure-PQ .zt S3 endpoint and local VFS cache dir.";
      };

      sccacheEndpoint = lib.mkOption {
        type = lib.types.str;
        default = "https://s3.zt:18901";
        description = "Native Hanzo ZT Pure-PQ TLS 1.3 S3 endpoint for sccache (s3.zt:18901).";
      };

      sccacheBucket = lib.mkOption {
        type = lib.types.str;
        default = "hanzo-sccache";
        description = "Object storage bucket name for sccache.";
      };

      sccacheDir = lib.mkOption {
        type = lib.types.str;
        default = "/var/cache/hanzo-vfs/sccache";
        description = "Local NVMe/VFS fallback cache directory for sccache.";
      };

      tmpfsDir = lib.mkOption {
        type = lib.types.str;
        default = "/run/hanzo-build";
        description = "RAM-backed tmpfs mount for zero-fsync intermediate build artifacts.";
      };

      tmpfsSize = lib.mkOption {
        type = lib.types.str;
        default = "25%";
        description = "Upper size limit for the /run/hanzo-build tmpfs mount.";
      };
    };
  };

  options.hanzo.vfs = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable unified hanzo-vfs systemd service over Pure-PQ ZAP with strict native CA trust.";
    };

    endpoint = lib.mkOption {
      type = lib.types.str;
      default = "zap+pq://s3-ha.zt:18901";
      description = "Pure-PQ ZAP storage endpoint over native Hanzo ZT (.zt).";
    };

    caCert = lib.mkOption {
      type = lib.types.str;
      default = "/etc/hanzo/pki/ca.crt";
      description = "Native Hanzo Root CA PEM path for strict sslmode=verify-full verification.";
    };

    sslMode = lib.mkOption {
      type = lib.types.enum [ "verify-full" "verify-ca" ];
      default = "verify-full";
      description = "TLS verification mode for hanzo-vfs (strict verify-full default; plaintext forbidden).";
    };

    cacheDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/cache/hanzo-vfs";
      description = "Local NVMe read/write cache directory for hanzo-vfs.";
    };

    journalDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/hanzo/vfs-journal";
      description = "Local NVMe write-ahead journal directory for hanzo-vfs.";
    };

    binaryPath = lib.mkOption {
      type = lib.types.str;
      default = "/run/hanzo-bin/hanzo-vfs";
      description = "Runtime bind-mounted hanzo-vfs binary path (fallback when hanzo.vfs.package is null).";
    };

    package = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = null;
      description = "Optional Nix package providing bin/hanzo-vfs.";
    };

    volumes = lib.mkOption {
      type = lib.types.listOf volumeType;
      default = [
        {
          name = "workspace";
          mountPoint = "/var/lib/hanzo/vfs/workspace";
          remotePath = "workspace";
          readOnly = false;
        }
      ];
      description = "Declarative list of VFS volumes mounted by hanzo-vfs serve.";
    };
  };

  config = lib.mkMerge [
    # 1. Block & FS I/O tuning
    (lib.mkIf (cfg.enable && cfg.block.enable) {
      services.udev.extraRules = ''
        # Hanzo OS SOTA NVMe & virtio-blk queue tuning (profile=${cfg.profile}, read_ahead_kb=${toString cfg.block.readAheadKb})
        ACTION=="add|change", SUBSYSTEM=="block", ENV{DEVTYPE}=="disk", KERNEL=="nvme*n*", ATTR{queue/scheduler}="none", ATTR{queue/nr_requests}="${toString cfg.block.nrRequests}", ATTR{queue/nomerges}="${toString cfg.block.nomerges}", ATTR{queue/read_ahead_kb}="${toString cfg.block.readAheadKb}"
        ACTION=="add|change", SUBSYSTEM=="block", ENV{DEVTYPE}=="disk", KERNEL=="vd*", ATTR{queue/scheduler}="none", ATTR{queue/nr_requests}="${toString cfg.block.nrRequests}", ATTR{queue/nomerges}="${toString cfg.block.nomerges}", ATTR{queue/read_ahead_kb}="${toString cfg.block.readAheadKb}"
      '';

      boot.kernel.sysctl = {
        "kernel.io_uring_disabled" = lib.mkOverride 900 0;
        "fs.aio-max-nr" = lib.mkOverride 900 cfg.block.aioMaxNr;
        "fs.file-max" = lib.mkOverride 900 cfg.block.fileMax;
        "fs.inotify.max_user_watches" = lib.mkOverride 900 cfg.block.inotifyMaxUserWatches;
        "fs.inotify.max_user_instances" = lib.mkOverride 900 cfg.block.inotifyMaxUserInstances;
      };

      fileSystems = lib.mapAttrs (_mountPoint: spec: {
        device = spec.device;
        fsType = spec.fsType;
        options = cfg.block.mountOptions ++ spec.extraOptions;
      }) cfg.block.localMounts;
    })

    # 2. Memory, Page Cache, ZRAM & MGLRU
    (lib.mkIf (cfg.enable && cfg.memory.enable) {
      zramSwap = lib.mkIf cfg.memory.zramEnable {
        enable = lib.mkOverride 900 true;
        algorithm = lib.mkOverride 900 cfg.memory.zramAlgorithm;
        memoryPercent = lib.mkOverride 900 cfg.memory.zramMemoryPercent;
        priority = lib.mkOverride 900 cfg.memory.zramPriority;
      };

      boot.kernel.sysctl = {
        "vm.swappiness" = lib.mkOverride 900 cfg.memory.swappiness;
        "vm.vfs_cache_pressure" = lib.mkOverride 900 cfg.memory.vfsCachePressure;
        "vm.dirty_background_ratio" = lib.mkOverride 900 cfg.memory.dirtyBackgroundRatio;
        "vm.dirty_ratio" = lib.mkOverride 900 cfg.memory.dirtyRatio;
        "vm.dirty_expire_centisecs" = lib.mkOverride 900 cfg.memory.dirtyExpireCentisecs;
        "vm.dirty_writeback_centisecs" = lib.mkOverride 900 cfg.memory.dirtyWritebackCentisecs;
        "vm.max_map_count" = lib.mkOverride 900 cfg.memory.maxMapCount;
      };

      boot.kernelParams = [
        "transparent_hugepage=${cfg.memory.transparentHugepage}"
      ];

      systemd.services.hanzo-mglru = {
        description = "Hanzo OS MGLRU & Transparent Hugepage Runtime Activation";
        wantedBy = [ "multi-user.target" ];
        after = [ "local-fs.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = pkgs.writeShellScript "hanzo-mglru-enable" ''
            set -euo pipefail
            if [ -w /sys/kernel/mm/lru_gen/enabled ]; then
              printf '%s\n' '${toString cfg.memory.mglruEnabled}' > /sys/kernel/mm/lru_gen/enabled
            fi
            if [ -w /sys/kernel/mm/transparent_hugepage/enabled ]; then
              printf '%s\n' '${cfg.memory.transparentHugepage}' > /sys/kernel/mm/transparent_hugepage/enabled
            fi
            if [ -w /sys/kernel/mm/transparent_hugepage/defrag ]; then
              printf '%s\n' '${cfg.memory.transparentHugepage}' > /sys/kernel/mm/transparent_hugepage/defrag
            fi
          '';
        };
      };
    })

    # 3. Pure-PQ Mesh & High-Throughput Networking
    (lib.mkIf (cfg.enable && cfg.network.enable) {
      boot.kernelModules = [
        "tcp_bbr"
        "sch_fq"
        "nf_conntrack"
      ];

      boot.kernel.sysctl = {
        "net.core.default_qdisc" = lib.mkOverride 900 cfg.network.defaultQdisc;
        "net.ipv4.tcp_congestion_control" = lib.mkOverride 900 cfg.network.tcpCongestionControl;
        "net.ipv4.tcp_fastopen" = lib.mkOverride 900 cfg.network.tcpFastopen;
        "net.ipv4.tcp_tw_reuse" = lib.mkOverride 900 cfg.network.tcpTwReuse;
        "net.core.somaxconn" = lib.mkOverride 900 cfg.network.somaxconn;
        "net.core.netdev_max_backlog" = lib.mkOverride 900 cfg.network.netdevMaxBacklog;
        "net.core.rmem_max" = lib.mkOverride 900 cfg.network.rmemMax;
        "net.core.wmem_max" = lib.mkOverride 900 cfg.network.wmemMax;
        "net.ipv4.tcp_rmem" = lib.mkOverride 900 cfg.network.tcpRmem;
        "net.ipv4.tcp_wmem" = lib.mkOverride 900 cfg.network.tcpWmem;
        "net.netfilter.nf_conntrack_max" = lib.mkOverride 900 cfg.network.nfConntrackMax;
      };
    })

    # 4. System /etc/gitconfig for huge monorepos & rapid CI clones
    (lib.mkIf (cfg.enable && cfg.git.enable) {
      environment.etc."gitconfig" = lib.mkOverride 900 {
        text = gitconfigText;
        mode = "0644";
      };
    })

    # 5. Parallel linkers (mold/lld), sccache, shared /var/cache/hanzo-vfs, and /run/hanzo-build tmpfs
    (lib.mkIf (cfg.enable && cfg.build.enable) {
      assertions = lib.optionals cfg.build.sccacheEnable [
        {
          assertion =
            !(lib.hasPrefix ("http" + "://") cfg.build.sccacheEndpoint)
            && !(lib.hasInfix ".svc.cluster.local" cfg.build.sccacheEndpoint)
            && !(lib.hasInfix ".hanzo.svc" cfg.build.sccacheEndpoint)
            && (builtins.match "^https://[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)*\\.zt(:[0-9]+)?(/.*)?$" cfg.build.sccacheEndpoint != null);
          message = "hanzo.perfIo.build.sccacheEndpoint must use Pure-PQ TLS 1.3 over native Hanzo ZT (https://*.zt, default https://s3.zt:18901).";
        }
      ];

      environment.systemPackages =
        (lib.optional (pkgs ? mold) pkgs.mold)
        ++ (lib.optional (pkgs ? lld) pkgs.lld)
        ++ (lib.optionals (cfg.build.sccacheEnable && (pkgs ? sccache)) [ pkgs.sccache ]);

      environment.etc."profile.d/hanzo-build-perf.sh" = {
        text = buildProfileScript;
        mode = "0644";
      };

      environment.sessionVariables = {
        HANZO_BUILD_LINKER = lib.mkOverride 900 cfg.build.linker;
        HANZO_BUILD_TMPDIR = lib.mkOverride 900 cfg.build.tmpfsDir;
        GOCACHE = lib.mkOverride 900 "${cfg.build.cacheRoot}/go-build";
        GOMODCACHE = lib.mkOverride 900 "${cfg.build.cacheRoot}/go-mod";
        CARGO_HOME = lib.mkOverride 900 "${cfg.build.cacheRoot}/cargo";
        BUN_INSTALL_CACHE_DIR = lib.mkOverride 900 "${cfg.build.cacheRoot}/bun";
      } // lib.optionalAttrs cfg.build.sccacheEnable {
        SCCACHE_ENDPOINT = lib.mkOverride 900 cfg.build.sccacheEndpoint;
        SCCACHE_BUCKET = lib.mkOverride 900 cfg.build.sccacheBucket;
        SCCACHE_DIR = lib.mkOverride 900 cfg.build.sccacheDir;
        SCCACHE_S3_USE_SSL = lib.mkOverride 900 "true";
        RUSTC_WRAPPER = lib.mkOverride 900 "sccache";
      };

      fileSystems.${cfg.build.tmpfsDir} = lib.mkOverride 900 {
        device = "tmpfs";
        fsType = "tmpfs";
        options = [ "noatime" "nosuid" "nodev" "mode=1777" "size=${cfg.build.tmpfsSize}" ];
      };

      systemd.tmpfiles.rules = [
        "d ${cfg.build.cacheRoot} 0775 root root -"
        "d ${cfg.build.cacheRoot}/go-build 0777 root root -"
        "d ${cfg.build.cacheRoot}/go-mod 0777 root root -"
        "d ${cfg.build.cacheRoot}/cargo 0777 root root -"
        "d ${cfg.build.cacheRoot}/bun 0777 root root -"
        "d ${cfg.build.sccacheDir} 0777 root root -"
        "d ${cfg.build.tmpfsDir} 1777 root root -"
      ];
    })

    # 6. Unified hanzo-vfs systemd service (Pure-PQ ZAP + strict native CA trust)
    (lib.mkIf vfsCfg.enable {
      assertions = [
        {
          assertion =
            lib.hasPrefix "zap+pq://" vfsCfg.endpoint
            && !(lib.hasInfix ".svc.cluster.local" vfsCfg.endpoint)
            && !(lib.hasInfix ".hanzo.svc" vfsCfg.endpoint)
            && (builtins.match "^zap\\+pq://[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)*\\.zt(:[0-9]+)?(/.*)?$" vfsCfg.endpoint != null);
          message = "hanzo.vfs.endpoint must use Pure-PQ ZAP over native Hanzo ZT (zap+pq://*.zt, default zap+pq://s3-ha.zt:18901).";
        }
        {
          assertion = lib.hasPrefix "/" vfsCfg.caCert && vfsCfg.caCert != "/";
          message = "hanzo.vfs.caCert must be an absolute path to the native Hanzo Root CA (default /etc/hanzo/pki/ca.crt).";
        }
        {
          assertion = vfsCfg.sslMode == "verify-full" || vfsCfg.sslMode == "verify-ca";
          message = "hanzo.vfs.sslMode must enforce strict TLS verification (verify-full or verify-ca).";
        }
      ];

      boot.kernelModules = [ "fuse" ];

      environment.etc."hanzo/vfs.json" = {
        text = vfsConfigJson;
        mode = "0644";
      };

      environment.sessionVariables = {
        HANZO_VFS_ENDPOINT = lib.mkOverride 900 vfsCfg.endpoint;
        HANZO_VFS_CA_CERT = lib.mkOverride 900 vfsCfg.caCert;
        HANZO_VFS_SSLMODE = lib.mkOverride 900 vfsCfg.sslMode;
        HANZO_VFS_CACHE_DIR = lib.mkOverride 900 vfsCfg.cacheDir;
        HANZO_VFS_JOURNAL_DIR = lib.mkOverride 900 vfsCfg.journalDir;
      };

      systemd.tmpfiles.rules = [
        "d /etc/hanzo 0755 root root -"
        "d ${vfsCfg.cacheDir} 0775 root root -"
        "d ${vfsCfg.journalDir} 0750 root root -"
        "d /var/lib/hanzo/vfs 0755 root root -"
      ] ++ map (v: "d ${v.mountPoint} 0755 root root -") vfsCfg.volumes;

      systemd.services.hanzo-vfs = {
        description = "Hanzo Unified VFS Daemon (hanzo-vfs serve over Pure-PQ ZAP)";
        wantedBy = [ "multi-user.target" ];
        after = [ "local-fs.target" "network-online.target" "hanzo-pki-trust.service" ];
        wants = [ "local-fs.target" "network-online.target" ];
        path = with pkgs; [ coreutils fuse3 util-linux ]
          ++ lib.optional (vfsCfg.package != null) vfsCfg.package;
        environment = {
          HANZO_VFS_CONFIG = "/etc/hanzo/vfs.json";
          HANZO_VFS_ENDPOINT = vfsCfg.endpoint;
          HANZO_VFS_CA_CERT = vfsCfg.caCert;
          HANZO_VFS_SSLMODE = vfsCfg.sslMode;
          HANZO_VFS_CACHE_DIR = vfsCfg.cacheDir;
          HANZO_VFS_JOURNAL_DIR = vfsCfg.journalDir;
          SSL_CERT_FILE = vfsCfg.caCert;
        };
        unitConfig = lib.optionalAttrs (vfsCfg.package == null) {
          ConditionPathExists = [
            "|${vfsCfg.binaryPath}"
            "|/run/current-system/sw/bin/hanzo-vfs"
          ];
        };
        serviceConfig = {
          Type = "simple";
          ExecStart = pkgs.writeShellScript "hanzo-vfs-serve" ''
            set -euo pipefail
            if [ ! -s "${vfsCfg.caCert}" ]; then
              echo "hanzo-vfs: native CA certificate missing at ${vfsCfg.caCert}; refusing insecure start" >&2
              exit 1
            fi
            BIN=""
            ${lib.optionalString (vfsCfg.package != null) ''
            if [ -x "${vfsCfg.package}/bin/hanzo-vfs" ]; then
              BIN="${vfsCfg.package}/bin/hanzo-vfs"
            fi
            ''}
            if [ -z "$BIN" ] && [ -x "${vfsCfg.binaryPath}" ]; then
              BIN="${vfsCfg.binaryPath}"
            elif [ -z "$BIN" ] && command -v hanzo-vfs >/dev/null 2>&1; then
              BIN="$(command -v hanzo-vfs)"
            fi
            if [ -z "$BIN" ]; then
              echo "hanzo-vfs: binary not found at ${vfsCfg.binaryPath} or PATH" >&2
              exit 1
            fi
            mkdir -p "${vfsCfg.cacheDir}" "${vfsCfg.journalDir}"
            exec "$BIN" serve \
              --config=/etc/hanzo/vfs.json \
              --endpoint="${vfsCfg.endpoint}" \
              --ca-cert="${vfsCfg.caCert}" \
              --sslmode="${vfsCfg.sslMode}" \
              --cache-dir="${vfsCfg.cacheDir}" \
              --journal-dir="${vfsCfg.journalDir}" \
              ${vfsVolumeFlags}
          '';
          LimitNOFILE = 2097152;
          LimitMEMLOCK = "infinity";
          OOMScoreAdjust = -400;
          Restart = "on-failure";
          RestartSec = "3s";
          TimeoutStopSec = 15;
        };
      };
    })
  ];
}
