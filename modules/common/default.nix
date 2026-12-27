# modules/common/default.nix — Shared Hanzo OS base settings, fonts, CLI tools, and Hanzo runtime base.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

let
  hanzoPkgs = import ../../apps/packages { inherit pkgs; };
in
{
  imports = [
    ../../node/host-hygiene.nix
    ../../node/mem-io-tuning.nix
  ];

  # Out-of-the-box bare-metal memory, NVMe I/O, journald, build.slice, and zero-bloat tuning
  hanzo.tuning.enable = lib.mkDefault true;
  hanzo.hostHygiene = {
    enable = lib.mkDefault true;
    journald = {
      enable = lib.mkDefault true;
      systemMaxUse = lib.mkDefault "200M";
      runtimeMaxUse = lib.mkDefault "64M";
    };
  };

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
