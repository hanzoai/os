# Declarative native accelerator profiles for Hanzo fleet hosts.
#
# Replaces ad-hoc per-host systemd drop-ins (such as LD_LIBRARY_PATH / --device
# overrides) with a single typed profile declaration consumed by native host
# services (`hanzod`, `enso`, `kai`, `zen`) without pushing them into k8s.
{ config, lib, ... }:

let
  cfg = config.hanzo.accelerator;

  profiles = {
    "nvidia-gb10-cuda" = {
      device = "cuda";
      env = {
        HANZO_ACCELERATOR = "nvidia-gb10-cuda";
        HANZO_DEVICE = "cuda";
        KAI_DEVICE = "cuda";
        CUDA_VISIBLE_DEVICES = cfg.cudaVisibleDevices;
        LD_LIBRARY_PATH = cfg.cudaLibraryPath;
      };
    };

    "amd-strix-halo-rocm" = {
      device = "rocm";
      env = {
        HANZO_ACCELERATOR = "amd-strix-halo-rocm";
        HANZO_DEVICE = "rocm";
        KAI_DEVICE = "rocm";
        ROCM_PATH = cfg.rocmPath;
        HSA_OVERRIDE_GFX_VERSION = cfg.rocmGfxOverride;
        GPU_MAX_ALLOC_PERCENT = "100";
        GPU_SINGLE_ALLOC_PERCENT = "100";
        LD_LIBRARY_PATH = "${cfg.rocmPath}/lib";
      };
    };

    "apple-silicon-metal" = {
      device = "metal";
      env = {
        HANZO_ACCELERATOR = "apple-silicon-metal";
        HANZO_DEVICE = "metal";
        KAI_DEVICE = "metal";
        GGML_METAL = "1";
        METAL_DEVICE_WRAPPER_TYPE = "1";
      };
    };

    "cpu-only" = {
      device = "cpu";
      env = {
        HANZO_ACCELERATOR = "cpu-only";
        HANZO_DEVICE = "cpu";
        KAI_DEVICE = "cpu";
        RAYON_NUM_THREADS = toString cfg.cpuThreads;
        OMP_NUM_THREADS = toString cfg.cpuThreads;
      };
    };
  };

  selected = profiles.${cfg.profile};
in
{
  options.hanzo.accelerator = {
    enable = lib.mkEnableOption "Hanzo declarative native accelerator profile";

    profile = lib.mkOption {
      type = lib.types.enum [
        "nvidia-gb10-cuda"
        "amd-strix-halo-rocm"
        "apple-silicon-metal"
        "cpu-only"
      ];
      default = "cpu-only";
      description = ''
        Hardware accelerator profile for native host inference and daemon workloads:
          - nvidia-gb10-cuda: NVIDIA DGX Spark / GB10 ARM64 CUDA unified memory
          - amd-strix-halo-rocm: AMD Ryzen AI Max+ (Strix Halo) ROCm unified memory
          - apple-silicon-metal: Apple Silicon Metal (cross-host declarative metadata)
          - cpu-only: Bounded CPU execution with explicit thread caps
      '';
    };

    cudaVisibleDevices = lib.mkOption {
      type = lib.types.str;
      default = "0";
      description = "CUDA_VISIBLE_DEVICES value for nvidia-gb10-cuda.";
    };

    cudaLibraryPath = lib.mkOption {
      type = lib.types.str;
      default = "/usr/local/cuda/targets/sbsa-linux/lib:/usr/local/cuda/lib64";
      description = "CUDA shared library search path for nvidia-gb10-cuda.";
    };

    rocmPath = lib.mkOption {
      type = lib.types.str;
      default = "/opt/rocm";
      description = "ROCm installation root for amd-strix-halo-rocm.";
    };

    rocmGfxOverride = lib.mkOption {
      type = lib.types.str;
      default = "11.5.1";
      description = "HSA_OVERRIDE_GFX_VERSION target for AMD Strix Halo (gfx1151).";
    };

    cpuThreads = lib.mkOption {
      type = lib.types.ints.positive;
      default = 4;
      description = "Thread cap (RAYON_NUM_THREADS / OMP_NUM_THREADS) for cpu-only hosts.";
    };

    extraEnvironment = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "Non-secret accelerator tuning variables merged into computed environment.";
    };

    device = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      description = "Computed short accelerator device flag (cuda, rocm, metal, cpu) for native services.";
    };

    environment = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      readOnly = true;
      description = "Computed environment variables exported to native Hanzo services.";
    };
  };

  config = lib.mkMerge [
    {
      hanzo.accelerator.device = selected.device;
      hanzo.accelerator.environment = selected.env // cfg.extraEnvironment;
    }

    (lib.mkIf cfg.enable {
      environment.sessionVariables = config.hanzo.accelerator.environment;
    })

    (lib.mkIf (cfg.enable && cfg.profile == "amd-strix-halo-rocm") {
      boot.kernelModules = [ "amdgpu" ];
    })
  ];
}
