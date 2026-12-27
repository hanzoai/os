# hosts/ubuntu/default.nix — Non-destructive NixOS-on-Ubuntu Home Manager overlay for Ubuntu 24.04/26.04+ (x86_64 & aarch64).
# Runs Hanzo Desktop side-by-side with GNOME via GDM Wayland session without touching APT, GNOME, or host GPU drivers.
# All GPU/LLM workloads are scheduled via hanzod; native KVM sandboxing uses hanzo-vm + hanzoai/vfs.
# Pair with installers/ubuntu/apply-host-overlay.sh for host KVM/FD/sysctl/earlyoom hardening.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

{
  imports = [
    ../../modules/home-manager/hanzo-desktop.nix
  ];

  home.username = lib.mkDefault "hanzo";
  home.homeDirectory = lib.mkDefault "/home/${config.home.username}";
  home.stateVersion = lib.mkDefault "25.05";

  targets.genericLinux.enable = true;

  hanzo.desktop = {
    enable = true;
    theme = lib.mkDefault "obsidian";
    accelerator = lib.mkDefault "auto";
    workspaceProfile = lib.mkDefault "personal";
    enableHyprland = true;
    enableHanzodService = true;
    enableAppLaunchers = true;
    enableNativeStackEnv = true;
    preserveHostGpuDrivers = true;
  };

  home.sessionVariables = {
    HANZO_HOST_PROFILE = lib.mkDefault "ubuntu";
    HANZO_ARCH = lib.mkDefault (if pkgs.stdenv.hostPlatform.isAarch64 then "aarch64" else "x86_64");
  };
}
