#!/usr/bin/env bash
# Validate declarative Hanzo OS host-hygiene, accelerator, and native-service modules.
# Runs nix-instantiate --parse (when Nix is installed), bash -n syntax checks on
# helper scripts, and a static secret-leak guard.
set -euo pipefail

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(CDPATH= cd -- "$script_dir/.." && pwd)
export PATH="/nix/var/nix/profiles/default/bin:${HOME}/.nix-profile/bin:${PATH}"

echo "== hanzoai/os declarative module checks =="

# 1. Verify bash syntax of helper scripts.
for sh_file in "$root/node/scripts/"*.sh "$root/installers/migrate-evo-hanzo-os.sh" "$root/tests/distroless_test.sh"; do
  [ -f "$sh_file" ] || continue
  bash -n "$sh_file"
  echo "ok: bash -n ${sh_file#$root/}"
done

# 2. Parse every .nix file with nix-instantiate --parse if Nix is present.
nix_files=(
  "$root/flake.nix"
  "$root/system/configuration.nix"
  "$root/hosts/native/default.nix"
  "$root/hosts/evo/default.nix"
  "$root/hosts/van/default.nix"
  "$root/hosts/linux/default.nix"
  "$root/hosts/linux/rocm.nix"
  "$root/hosts/linux/cuda.nix"
  "$root/hosts/dgx/default.nix"
  "$root/modules/common/default.nix"
  "$root/modules/home-manager/hanzo-desktop.nix"
  "$root/modules/system/hanzo-os.nix"
  "$root/modules/system/headless.nix"
  "$root/modules/system/iso.nix"
  "$root/runtime/hanzod/default.nix"
  "$root/hardware/amd/default.nix"
  "$root/hardware/arm64/default.nix"
  "$root/apps/compatibility/default.nix"
  "$root/apps/registry/default.nix"
  "$root/apps/bundles/default.nix"
  "$root/apps/packages/default.nix"
  "$root/node/default.nix"
  "$root/node/grid.nix"
  "$root/node/host-hygiene.nix"
  "$root/node/mem-io-tuning.nix"
  "$root/node/vm.nix"
  "$root/node/accelerators.nix"
  "$root/node/native-services.nix"
  "$root/node/si-at-home.nix"
  "$root/node/hw-bc250.nix"
  "$root/node/hw-rog-ally-x.nix"
  "$root/node/hw-gaming-pc.nix"
  "$root/sandbox/default.nix"
  "$root/distroless/default.nix"
)
if command -v nix-instantiate >/dev/null 2>&1; then
  for nf in "${nix_files[@]}"; do
    nix-instantiate --parse "$nf" >/dev/null
    echo "ok: nix-instantiate --parse ${nf#$root/}"
  done
else
  echo "note: nix-instantiate unavailable; falling back to balanced-delimiter check"
  python3 - "${nix_files[@]}" <<'PY'
import sys, pathlib
for p in sys.argv[1:]:
    txt = pathlib.Path(p).read_text()
    assert txt.count("{") == txt.count("}"), f"unbalanced braces in {p}"
    assert txt.count("[") == txt.count("]"), f"unbalanced brackets in {p}"
    print(f"ok: basic syntax check {p}")
PY
fi

# 3. Verify all required host hygiene, accelerator profiles, resource budgets, and local-first keys exist.
python3 - "$root" <<'PY'
import pathlib, sys

root = pathlib.Path(sys.argv[1])
hygiene = (root / "node/host-hygiene.nix").read_text()
for needle in [
    'default = "200M"',
    'default = "64M"',
    'RuntimeMaxUse=',
    'default = "7day"',
    'default = "30s"',
    'default = 1000',
    '10-hanzo-noise-filter.conf',
    'hanzo-disk-gc',
    'hanzo-rust-autoclean',
]:
    assert needle in hygiene, f"missing {needle!r} in node/host-hygiene.nix"

tuning = (root / "node/mem-io-tuning.nix").read_text()
for needle in [
    "options.hanzo.tuning",
    '"vm.swappiness"',
    '"vm.vfs_cache_pressure"',
    '"vm.dirty_background_ratio"',
    '"vm.dirty_ratio"',
    '"vm.watermark_scale_factor"',
    '"vm.page-cluster"',
    '"vm.max_map_count"',
    '"fs.file-max"',
    '"fs.inotify.max_user_watches"',
    '"fs.inotify.max_user_instances"',
    '"net.core.rmem_max"',
    '"net.core.wmem_max"',
    '"net.ipv4.tcp_keepalive_time"',
    "DefaultLimitNOFILE=",
    "default = 2097152;",
    "forbidOutOfBandLlmDaemons",
    'ManagedOOMPreference = "avoid";',
    'ManagedOOMMemoryPressure = "kill";',
    'fileSystems."/dev/shm"',
    "r8127DisableEee",
    "transparent_hugepage=",
    "/sys/kernel/mm/transparent_hugepage/enabled",
    "/sys/kernel/mm/transparent_hugepage/defrag",
    "/sys/kernel/mm/lru_gen/enabled",
    "if pkgs.stdenv.hostPlatform.isAarch64 then 3 else 7",
    "zramSwap",
    'algorithm = lib.mkDefault "zstd"',
    "zswap.compressor=zstd",
    "/sys/kernel/mm/ksm/run",
    "services.earlyoom",
    "pkgs.hanzo-vm or null",
    'import ./vm.nix',
    'KERNEL=="nvme[0-9]*n[0-9]*"',
    'ATTR{queue/scheduler}="none"',
    'ATTR{queue/read_ahead_kb}=',
    "services.postfix.enable",
    "virtualisation.libvirtd.enable",
    "systemd.slices.build",
    'default = "400%"',
    'default = "8G"',
    'default = "12G"',
    'default = "2G"',
    "hanzo-build",
    "cfg.vmRuntime.package",
    "systemd.slices.hanzo-vm",
]:
    assert needle in tuning, f"missing {needle!r} in node/mem-io-tuning.nix"

vm = (root / "node/vm.nix").read_text()
assert "tuning.enable && vm.enable" in vm
assert 'serviceConfig.SupplementaryGroups = [ "kvm" ]' in vm
assert 'environment.HANZO_VM_BIN' in vm and '"${vm.package}/bin/hanzo-vm"' in vm
for profile in ["hanzo-os", "headless"]:
    unit = (root / f"modules/system/{profile}.nix").read_text()
    daemon = unit.split("systemd.services.hanzod =", 1)[1].split("systemd.services.hanzo-appd", 1)[0]
    assert "import ../../node/vm.nix" in daemon, f"{profile} missing native VM configuration"
for directory in ("hosts", "modules", "node"):
    for path in (root / directory).rglob("*.nix"):
        source = path.read_text()
        for tool in ("cloud-hypervisor", "virtiofsd", "containerd-shim", "runsc", "winOndemand"):
            assert tool not in source, f"external VM runtime {tool} in {path}"

common_nix = (root / "modules/common/default.nix").read_text()
for needle in [
    "../../node/host-hygiene.nix",
    "../../node/mem-io-tuning.nix",
    "hanzo.tuning.enable = lib.mkDefault true;",
    "hanzo.hostHygiene",
    'systemMaxUse = lib.mkDefault "200M";',
    'runtimeMaxUse = lib.mkDefault "64M";',
]:
    assert needle in common_nix, f"missing {needle!r} in modules/common/default.nix"

accel = (root / "node/accelerators.nix").read_text()
for profile in [
    "nvidia-gb10-cuda",
    "amd-strix-halo-rocm",
    "apple-silicon-metal",
    "cpu-only",
]:
    assert f'"{profile}"' in accel, f"missing profile {profile!r} in node/accelerators.nix"

native = (root / "node/native-services.nix").read_text()
for needle in [
    "MemoryHigh",
    "MemoryMax",
    "CPUQuota",
    "IOWeight",
    "HANZO_LOCAL_FIRST",
    "hanzo-hanzod",
    "hanzo-enso",
    "hanzo-kai",
    "hanzo-zen",
]:
    assert needle in native, f"missing {needle!r} in node/native-services.nix"
assert "network-online.target" not in native.replace("`network-online.target`", ""), \
    "native services must not require network-online.target for local-first boot"

# 3b. Verify native hanzo-kube (/etc/hanzo/kube + Hanzo IAM OIDC), OS branding, linuxCompat, apps99, and evo convergence.
hanzo_os_nix = (root / "modules/system/hanzo-os.nix").read_text()
for needle in [
    'distroName = lib.mkDefault "Hanzo OS";',
    'distroId = lib.mkDefault "hanzo";',
    'vendorName = lib.mkDefault "Hanzo AI";',
    'vendorId = lib.mkDefault "hanzo";',
    'VERSION_CODENAME = lib.mkDefault "sovereign";',
    'linuxCompat.enable = lib.mkOption',
    'configDir = lib.mkOption',
    'default = "/etc/hanzo/kube"',
    'default = "/var/lib/hanzo/kube"',
    'default = "https://hanzo.id"',
    'default = "hanzo-kube"',
    'default = "400%"',
    'write-kubeconfig:',
    'write-kubeconfig-mode: "0600"',
    '- traefik',
    '- servicelb',
    'oidc-issuer-url=',
    'oidc-client-id=',
    'systemd.services.hanzo-kube',
    'apps99 = {',
]:
    assert needle in hanzo_os_nix, f"missing {needle!r} in modules/system/hanzo-os.nix"

iso_nix = (root / "modules/system/iso.nix").read_text()
for needle in [
    'distroName = lib.mkForce "Hanzo OS";',
    'distroId = lib.mkForce "hanzo";',
    'vendorName = lib.mkForce "Hanzo AI";',
    'vendorId = lib.mkForce "hanzo";',
    'isoImage.isoBaseName = lib.mkForce "hanzo-os";',
    'install-hanzo-os.sh',
]:
    assert needle in iso_nix, f"missing {needle!r} in modules/system/iso.nix"

packages_nix = (root / "apps/packages/default.nix").read_text()
for needle in [
    'switch)',
    'install)',
    'rollback)',
    'hanzo-linux-compat = compat.hanzoLinuxCompat;',
]:
    assert needle in packages_nix, f"missing {needle!r} in apps/packages/default.nix"

evo_nix = (root / "hosts/evo/default.nix").read_text()
for needle in [
    'apps99.enable = true',
    'gnome.enable = lib.mkDefault true',
    'profile = "amd-strix-halo-rocm"',
    'memoryLow = "1G"',
    'ksm.enable = lib.mkDefault true',
    'vmRuntime = {',
    'configDir = "/etc/hanzo/kube"',
    'dataDir = "/var/lib/hanzo/kube"',
    'iamIssuer = "https://hanzo.id"',
    'iamClientId = "hanzo-kube"',
    'HANZO_CONFIG_DIR = "/etc/hanzo"',
    'KUBECONFIG = "/etc/hanzo/kube/kubeconfig.yaml"',
]:
    assert needle in evo_nix, f"missing {needle!r} in hosts/evo/default.nix"
assert "k3sGuard" not in evo_nix, "hosts/evo/default.nix must not enable legacy k3sGuard"

van_nix = (root / "hosts/van/default.nix").read_text()
assert "services.xserver.desktopManager.gnome.enable = lib.mkForce false;" in van_nix, \
    "hosts/van/default.nix must explicitly keep GNOME disabled on headless host"

flake_nix = (root / "flake.nix").read_text()
assert "evo = evoSystem;" in flake_nix and "hanzo-os-evo = evoSystem;" in flake_nix, \
    "flake.nix must expose both .#evo and .#hanzo-os-evo"
assert "memIoTuning = import ./node/mem-io-tuning.nix;" in flake_nix, \
    "flake.nix must export nixosModules.memIoTuning"

# 3c. Verify SI @ Home module, hardware profiles, and flake exports.
si_at_home = (root / "node/si-at-home.nix").read_text()
for needle in [
    "options.hanzo.siAtHome",
    '"https://api.hanzo.ai"',
    "settlementContract",
    '"0xc591B82e48bFeCC1c649925FCD11ae90018fd66F"',
    "evoEpochRegistry",
    '"0xb5A54Dd0488906Ea8214822d2110d29bB3a348Ac"',
    "--settlement-contract",
    "--evo-registry",
    "^0x[0-9a-fA-F]{40}$",
    "walletAddressFile",
    "LoadCredential",
    "builtins.storeDir",
    '"127.0.0.1:36900"',
    '"inference"',
    '"rlvr-rollout"',
    '"blind-eval"',
    '"zen7-nano"',
    '"zen7-mini"',
    '"zen7-35b-a3b"',
    "onlyWhenOnAC",
    "pauseOnGameProcess",
    "powerLimitWatts",
    "systemd.services.hanzo-si-at-home",
    'KillSignal = "SIGTERM"',
    "ConditionACPower",
]:
    assert needle in si_at_home, f"missing {needle!r} in node/si-at-home.nix"

bc250 = (root / "node/hw-bc250.nix").read_text()
for needle in [
    '"amdgpu.sg_display=0"',
    "hardware.graphics.enable = true;",
    "zramSwap.enable = lib.mkDefault false;",
    'profile = lib.mkDefault "bc250";',
    'modelTier = lib.mkDefault "zen7-mini";',
]:
    assert needle in bc250, f"missing {needle!r} in node/hw-bc250.nix"

ally = (root / "node/hw-rog-ally-x.nix").read_text()
for needle in [
    "useOSProber = lib.mkDefault true;",
    "enable = true;",
    'profile = lib.mkDefault "rog-ally-x";',
    'modelTier = lib.mkDefault "zen7-mini";',
    "onlyWhenOnAC = lib.mkDefault true;",
]:
    assert needle in ally, f"missing {needle!r} in node/hw-rog-ally-x.nix"

gaming = (root / "node/hw-gaming-pc.nix").read_text()
for needle in [
    "useOSProber = lib.mkDefault true;",
    'profile = lib.mkDefault "gaming-pc";',
    'modelTier = lib.mkDefault "auto";',
    "pauseOnGameProcess = lib.mkDefault true;",
]:
    assert needle in gaming, f"missing {needle!r} in node/hw-gaming-pc.nix"

for export_needle in [
    "siAtHome = ./node/si-at-home.nix;",
    "bc250 = ./node/hw-bc250.nix;",
    "rogAllyX = ./node/hw-rog-ally-x.nix;",
    "gamingPc = ./node/hw-gaming-pc.nix;",
    "hanzo-bc250 = mkSiAtHomeHost",
    "hanzo-rog-ally-x = mkSiAtHomeHost",
    "hanzo-gaming-pc = mkSiAtHomeHost",
]:
    assert export_needle in flake_nix, f"missing {export_needle!r} in flake.nix"

for check_dir in [root / "hosts/evo", root / "modules/system"]:
    for f in check_dir.rglob("*"):
        if f.is_file():
            assert "/etc/rancher" not in f.read_text(), f"forbidden /etc/rancher reference in {f}"

# 4. Guard against hardcoded secrets and private LAN IPs across node/, hosts/{evo,van}/, modules/system/.
import re
secret_re = re.compile(r'(?i)(initialPassword|hashedPassword|password|api[_-]?key|secret[_-]?key|bearer\s+[A-Za-z0-9._-]{16,})\s*=\s*"[^"]+"')
lan_ip_re = re.compile(r'\b10\.(0\.0|44\.\d+)\.\d+\b')
for check_dir in [root / "node", root / "hosts/evo", root / "hosts/van", root / "modules/system"]:
    for f in check_dir.rglob("*"):
        if f.is_file():
            text = f.read_text()
            m = secret_re.search(text)
            assert m is None, f"potential hardcoded secret in {f}: {m.group(0)}"
            ipm = lan_ip_re.search(text)
            assert ipm is None, f"forbidden private LAN IP in {f}: {ipm.group(0)}"

print("ok: declarative invariants & zero-secret checks passed")
PY

if command -v nix >/dev/null 2>&1; then
  nix_eval=(nix --extra-experimental-features "nix-command flakes" eval --no-write-lock-file)
  for host in evo hanzo-os-van; do
    unit="${root}#nixosConfigurations.${host}.config.systemd.services.hanzod"
    "${nix_eval[@]}" --json "${unit}.serviceConfig.SupplementaryGroups" | grep -q '"kvm"'
    vm="$("${nix_eval[@]}" --raw "${unit}.environment.HANZO_VM_BIN")"
    [[ "$vm" == /*/bin/hanzo-vm ]]
    echo "ok: $host KVM node profile"
  done
else
  echo "SKIP: nix unavailable for KVM node evaluation"
fi

echo "PASS: all hanzoai/os declarative module checks passed"
