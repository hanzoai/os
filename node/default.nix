# Aggregate Hanzo OS node module.
#
# Imports cluster grid configuration alongside declarative host hygiene,
# native accelerator profiles, and cgroup-bounded local-first host services.
{ ... }:
{
  imports = [
    ./grid.nix
    ./host-hygiene.nix
    ./mem-io-tuning.nix
    ./accelerators.nix
    ./native-services.nix
    ./si-at-home.nix
  ];
}
