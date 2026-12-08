# nixos/configuration.nix — Entrypoint delegating to the unified hosts/nixos module.
# License: MIT OR Apache-2.0
{ ... }:

{
  imports = [
    ../hosts/nixos
  ];
}
