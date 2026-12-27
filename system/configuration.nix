# system/configuration.nix — Entrypoint delegating to the unified hosts/native module.
# License: MIT OR Apache-2.0
{ ... }:

{
  imports = [
    ../hosts/native
  ];
}
