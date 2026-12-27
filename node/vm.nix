# Shared by the desktop, headless and standalone node services.
{ config, lib }:
let
  tuning = config.hanzo.tuning;
  vm = tuning.vmRuntime;
in
lib.mkIf (tuning.enable && vm.enable) {
  environment.HANZO_VM_BIN =
    if vm.package != null then "${vm.package}/bin/hanzo-vm"
    else "/usr/local/bin/hanzo-vm";
  serviceConfig.SupplementaryGroups = [ "kvm" ];
}
