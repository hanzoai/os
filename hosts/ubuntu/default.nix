# hosts/ubuntu/default.nix — Non-destructive Home Manager profile for Ubuntu 24.04+ hosts.
# Runs Hanzo Desktop side-by-side with GNOME via GDM Wayland session without touching APT or GNOME.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

{
  imports = [
    ../../modules/home-manager/hanzo-desktop.nix
  ];

  home.username = lib.mkDefault "hanzo";
  home.homeDirectory = lib.mkDefault "/home/${config.home.username}";
  home.stateVersion = lib.mkDefault "24.05";

  targets.genericLinux.enable = true;

  hanzo.desktop = {
    enable = true;
    theme = lib.mkDefault "obsidian";
    enableHyprland = true;
    enableHanzodService = true;
    enableAppLaunchers = true;
    preserveHostGpuDrivers = true;
  };
}
