{ pkgs, ... }:
{
  home.username = "hanzo";
  home.homeDirectory = "/home/hanzo";
  home.stateVersion = "24.05";
  home.packages = with pkgs; [ git neovim ];
}
