# modules/home-manager/hanzo-desktop.nix — Portable declarative Hanzo Desktop.
# Works identically across Linux distributions, NVIDIA DGX OS, and native Hanzo OS without touching GNOME/system packages/drivers.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

let
  cfg = config.hanzo.desktop;
  hanzoPkgs = import ../../apps/packages { inherit pkgs; };
  isLinux = pkgs.stdenv.isLinux;

  themeDirMap = {
    obsidian = ../../desktop/themes/obsidian;
    vantablack = ../../desktop/themes/vantablack;
    light = ../../desktop/themes/light;
  };
  selectedThemeDir = themeDirMap.${cfg.theme};

  acceleratorEnv = {
    auto = { };
    cpu = {
      HANZO_ACCELERATOR = "cpu-only";
      HANZO_DEVICE = "cpu";
    };
    nvidia-cuda = {
      HANZO_ACCELERATOR = "nvidia-cuda";
      HANZO_DEVICE = "cuda";
      LIBVA_DRIVER_NAME = "nvidia";
      GBM_BACKEND = "nvidia-drm";
      __GLX_VENDOR_LIBRARY_NAME = "nvidia";
      WLR_NO_HARDWARE_CURSORS = "1";
    };
    amd-rocm = {
      HANZO_ACCELERATOR = "amd-strix-halo-rocm";
      HANZO_DEVICE = "rocm";
      HSA_OVERRIDE_GFX_VERSION = cfg.rocmGfxOverride;
      GPU_MAX_ALLOC_PERCENT = "100";
      GPU_SINGLE_ALLOC_PERCENT = "100";
      AMD_VULKAN_ICD = "RADV";
      LIBVA_DRIVER_NAME = "radeonsi";
    };
  }.${cfg.accelerator};
in
{
  options.hanzo.desktop = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable the portable Hanzo OS declarative desktop layer.";
    };

    theme = lib.mkOption {
      type = lib.types.enum [ "obsidian" "vantablack" "light" ];
      default = "obsidian";
      description = "Default Hanzo monochrome desktop theme.";
    };

    enableHyprland = lib.mkOption {
      type = lib.types.bool;
      default = isLinux;
      description = "Install Hyprland Wayland tiling configuration and session tools.";
    };

    enableHanzodService = lib.mkOption {
      type = lib.types.bool;
      default = isLinux;
      description = "Install systemd user unit for the single local hanzod runtime.";
    };

    enableAppLaunchers = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Install canonical 99-app .desktop launchers and apps-registry.json (IAM/entitlement gated).";
    };

    preserveHostGpuDrivers = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Set on Linux overlay / DGX hosts to strictly preserve host NVIDIA/CUDA/GB10 or AMD ROCm drivers.";
    };

    accelerator = lib.mkOption {
      type = lib.types.enum [ "auto" "nvidia-cuda" "amd-rocm" "cpu" ];
      default = "auto";
      description = "Hardware accelerator hint wired cleanly to hanzod + hanzo-desktop without replacing host GPU drivers.";
    };

    rocmGfxOverride = lib.mkOption {
      type = lib.types.str;
      default = "11.5.1";
      description = "HSA_OVERRIDE_GFX_VERSION for AMD Strix Halo (gfx1151) ROCm Linux overlay hosts.";
    };

    workspaceProfile = lib.mkOption {
      type = lib.types.enum [ "personal" "business" ];
      default = "personal";
      description = "HIP-1414 workspace boundary profile (personal or business; distinct scoped client state and IAM permissions).";
    };

    enableNativeStackEnv = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Export canonical native stack bindings (hanzo-vm, hanzoai/vfs, hanzod GPU scheduler, RUSTC_WRAPPER='').";
    };

    hanzodPort = lib.mkOption {
      type = lib.types.port;
      default = 3690;
      description = "Localhost port for hanzod intelligence & app daemon.";
    };

    enableBrowser = lib.mkOption {
      type = lib.types.bool;
      default = isLinux;
      description = "Install Firefox as the default Hanzo OS browser with ai.hanzo.zap native messaging and hanzo-browser Firefox BiDi defaults.";
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      home.packages = with pkgs; [
        git
        neovim
        jq
        curl
        ripgrep
        fd
        hanzoPkgs.hanzo-os
        hanzoPkgs.hanzo-desktop-open
        hanzoPkgs.hanzo-theme
        hanzoPkgs.hanzod
      ]
      ++ lib.optionals cfg.enableAppLaunchers [
        hanzoPkgs.hanzo-app-launchers
      ]
      ++ lib.optionals isLinux [
        hanzoPkgs.hanzo-build
      ]
      ++ lib.optionals (isLinux && cfg.enableBrowser) [
        firefox
      ]
      ++ lib.optionals (isLinux && cfg.enableHyprland) ([
        hanzoPkgs.hanzo-session
        foot
        alacritty
        waybar
        rofi-wayland
        mako
        wl-clipboard
        grim
        slurp
        swaybg
        brightnessctl
        xdg-utils
        quickshell
      ]
      ++ lib.optional (pkgs ? ghostty) pkgs.ghostty);

      # Shared Hanzo config: themes, shortcuts, and canonical 99-app registry
      xdg.configFile = {
        "hanzo/shortcuts.json".source = ../../desktop/shortcuts/shortcuts.json;
        "hanzo/themes/obsidian".source = ../../desktop/themes/obsidian;
        "hanzo/themes/vantablack".source = ../../desktop/themes/vantablack;
        "hanzo/themes/light".source = ../../desktop/themes/light;
        "hanzo/theme/current".text = "${cfg.theme}\n";
        "hanzo/theme/palette.json".source = "${selectedThemeDir}/palette.json";
        "hanzo/theme/Theme.qml".source = "${selectedThemeDir}/Theme.qml";
        "foot/hanzo-theme.ini".source = "${selectedThemeDir}/foot.ini";
        "alacritty/hanzo-theme.toml".source = "${selectedThemeDir}/alacritty.toml";
        "ghostty/hanzo-theme.conf".source = "${selectedThemeDir}/ghostty.conf";
      }
      // lib.optionalAttrs cfg.enableAppLaunchers {
        "hanzo/apps-registry.json".source = hanzoPkgs.hanzo-apps-registry;
      }
      // lib.optionalAttrs (isLinux && cfg.enableHyprland) {
        "hypr/hyprland.conf".source = ../../desktop/hyprland/hyprland.conf;
        "hypr/bindings.conf".source = ../../desktop/hyprland/bindings.conf;
        "hypr/autostart.conf".source = ../../desktop/hyprland/autostart.conf;
        "hypr/theme.conf".source = "${selectedThemeDir}/hyprland.conf";
        "quickshell/hanzo/shell.qml".source = ../../desktop/quickshell/shell.qml;
        "quickshell/hanzo/Theme.qml".source = ../../desktop/quickshell/Theme.qml;
        "quickshell/hanzo/Bar.qml".source = ../../desktop/quickshell/Bar.qml;
        "quickshell/hanzo/Launcher.qml".source = ../../desktop/quickshell/Launcher.qml;
        "quickshell/hanzo/AgentOverlay.qml".source = ../../desktop/quickshell/AgentOverlay.qml;
      };

      home.file = lib.optionalAttrs (isLinux && cfg.enableBrowser) {
        ".mozilla/native-messaging-hosts/ai.hanzo.zap.json".text = builtins.toJSON {
          name = "ai.hanzo.zap";
          description = "Hanzo Pure-PQ ZAP native messaging bridge (local UDS / *.zt :9999)";
          path = "/usr/local/bin/hanzo-zap-host";
          type = "stdio";
          allowed_extensions = [ "hanzo-ai@hanzo.ai" ];
        };
      };

      home.sessionVariables = {
        HANZO_DESKTOP_THEME = cfg.theme;
        HANZO_WORKSPACE_PROFILE = cfg.workspaceProfile;
        HANZOD_URL = "http://127.0.0.1:${toString cfg.hanzodPort}";
      }
      // lib.optionalAttrs cfg.enableBrowser {
        BROWSER = "firefox";
        HANZO_BROWSER_ENGINE = "firefox";
        HANZO_BROWSER_IDLE_TIMEOUT_MS = "0";
        HANZO_BROWSER_ZAP_SOCKET = "${config.home.homeDirectory}/.hanzo/node/hanzod.zap.sock";
      }
      // lib.optionalAttrs cfg.preserveHostGpuDrivers {
        HANZO_PRESERVE_HOST_DRIVERS = "1";
      }
      // lib.optionalAttrs cfg.enableNativeStackEnv {
        HANZO_VM_RUNTIME = "hanzo-vm";
        HANZO_VFS_PROVIDER = "hanzoai/vfs";
        HANZO_GPU_SCHEDULER = "hanzod";
        HANZO_DESKTOP_HOST = "hanzo-desktop";
        RUSTC_WRAPPER = "";
      }
      // acceleratorEnv;
    }

    (lib.mkIf (isLinux && cfg.enableHanzodService) {
      systemd.user.targets.hanzo-desktop = {
        Unit = {
          Description = "Hanzo OS Wayland Desktop Session Target";
          BindsTo = [ "graphical-session.target" ];
          After = [ "graphical-session-pre.target" ];
          Wants = [ "hanzod.service" ];
        };
        Install.WantedBy = [ "default.target" ];
      };

      systemd.user.services.hanzod = {
        Unit = {
          Description = "Hanzo Local Intelligence & App Runtime (native hanzod)";
          After = [ "network.target" ];
          Wants = [ "default.target" ];
        };
        Service = {
          Type = "simple";
          Environment = [
            "HANZOD_HOST=127.0.0.1"
            "HANZOD_PORT=${toString cfg.hanzodPort}"
            "HANZO_VM_RUNTIME=hanzo-vm"
            "HANZO_VFS_PROVIDER=hanzoai/vfs"
            "HANZO_GPU_SCHEDULER=hanzod"
            "HANZO_WORKSPACE_PROFILE=${cfg.workspaceProfile}"
          ];
          ExecStart = "${hanzoPkgs.hanzod}/bin/hanzod";
          Restart = "on-failure";
          RestartSec = 3;
          Nice = 0;
          LimitNOFILE = 2097152;
          ManagedOOMPreference = "avoid";
          CPUQuota = "200%";
          MemoryMax = "2G";
          TimeoutStopSec = 5;
          KillMode = "mixed";
        };
        Install.WantedBy = [ "hanzo-desktop.target" "default.target" ];
      };

      systemd.user.services.hanzo-appd = {
        Unit = {
          Description = "Hanzo Local App Bundle & AI Gateway (hanzo-appd)";
          After = [ "network.target" "hanzod.service" ];
          Wants = [ "hanzod.service" ];
        };
        Service = {
          Type = "simple";
          Environment = [
            "HANZO_APPD_HOST=127.0.0.1"
            "HANZO_APPD_PORT=3695"
            "HANZOD_URL=http://127.0.0.1:${toString cfg.hanzodPort}"
            "HANZO_ENGINE_URL=http://127.0.0.1:3692"
            "HANZO_PRIVATE_MODE=1"
            "HANZO_WORKSPACE_PROFILE=${cfg.workspaceProfile}"
          ];
          ExecStart = "${hanzoPkgs.hanzo-appd}/bin/hanzo-appd";
          Restart = "on-failure";
          RestartSec = 3;
          LimitNOFILE = 2097152;
          TimeoutStopSec = 5;
          KillMode = "mixed";
        };
        Install.WantedBy = [ "hanzo-desktop.target" "default.target" ];
      };
    })
  ]);
}
