# modules/common/default.nix — Shared NixOS base settings, fonts, CLI tools, and Hanzo runtime base.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

let
  hanzoPkgs = import ../../apps/packages { inherit pkgs; };
in
{
  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    auto-optimise-store = lib.mkDefault true;
    warn-dirty = false;
  };

  nixpkgs.config.allowUnfree = lib.mkDefault false;

  environment.systemPackages = with pkgs; [
    git
    neovim
    curl
    jq
    ripgrep
    fd
    tmux
    htop
    btop
    unzip
    zstd
    hanzoPkgs.hanzo-os
    hanzoPkgs.hanzo-desktop-open
    hanzoPkgs.hanzo-theme
    hanzoPkgs.hanzod
  ];

  environment.etc."hanzo/apps-registry.json".source = hanzoPkgs.hanzo-apps-registry;
  environment.etc."hanzo/shortcuts.json".source = ../../desktop/shortcuts/shortcuts.json;

  fonts.packages = with pkgs; [
    inter
    jetbrains-mono
    noto-fonts
  ];

  services.openssh.enable = lib.mkDefault true;
}
