{ config, pkgs, ... }:
{
  # Hanzo OS base: declarative, agent-first, store-backed.
  networking.hostName = "hanzo-os";
  services.openssh.enable = true;
  environment.systemPackages = with pkgs; [ git hanzo-mcp ];
  # The 99-app store channel and paywall gating land as modules once the
  # store API is pinned; agents are first-class (Omarchy doctrine, Hanzo edition).
}
