# home/home.nix — Portable Home Manager entrypoint delegating to Hanzo Desktop.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

{
  imports = [
    ../modules/home-manager/hanzo-desktop.nix
  ];

  home.username = lib.mkDefault "hanzo";
  home.homeDirectory = lib.mkDefault "/home/${config.home.username}";
  home.stateVersion = lib.mkDefault "25.05";

  hanzo.desktop.enable = true;
}
