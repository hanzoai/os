#!/usr/bin/env bash
# Validate declarative NixOS host-hygiene, accelerator, and native-service modules.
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
  "$root/hosts/evo/default.nix"
  "$root/modules/common/default.nix"
  "$root/modules/nixos/hanzo-os.nix"
  "$root/apps/registry/default.nix"
  "$root/apps/bundles/default.nix"
  "$root/node/default.nix"
  "$root/node/grid.nix"
  "$root/node/host-hygiene.nix"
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
    'default = "7day"',
    'default = "30s"',
    'default = 1000',
    '10-hanzo-noise-filter.conf',
    'hanzo-disk-gc',
    'hanzo-rust-autoclean',
]:
    assert needle in hygiene, f"missing {needle!r} in node/host-hygiene.nix"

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

# 3b. Verify native hanzo-kube (/etc/hanzo/kube + Hanzo IAM OIDC), apps99, and evo convergence.
hanzo_os_nix = (root / "modules/nixos/hanzo-os.nix").read_text()
for needle in [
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
    assert needle in hanzo_os_nix, f"missing {needle!r} in modules/nixos/hanzo-os.nix"

evo_nix = (root / "hosts/evo/default.nix").read_text()
for needle in [
    'apps99.enable = true',
    'configDir = "/etc/hanzo/kube"',
    'dataDir = "/var/lib/hanzo/kube"',
    'iamIssuer = "https://hanzo.id"',
    'iamClientId = "hanzo-kube"',
    'HANZO_CONFIG_DIR = "/etc/hanzo"',
    'KUBECONFIG = "/etc/hanzo/kube/kubeconfig.yaml"',
]:
    assert needle in evo_nix, f"missing {needle!r} in hosts/evo/default.nix"
assert "k3sGuard" not in evo_nix, "hosts/evo/default.nix must not enable legacy k3sGuard"

flake_nix = (root / "flake.nix").read_text()
assert "evo = evoSystem;" in flake_nix and "hanzo-os-evo = evoSystem;" in flake_nix, \
    "flake.nix must expose both .#evo and .#hanzo-os-evo"

# 3c. Verify SI @ Home module, hardware profiles, and flake exports.
si_at_home = (root / "node/si-at-home.nix").read_text()
for needle in [
    "options.hanzo.siAtHome",
    '"https://api.hanzo.ai"',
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

for check_dir in [root / "hosts/evo", root / "modules/nixos"]:
    for f in check_dir.rglob("*"):
        if f.is_file():
            assert "/etc/rancher" not in f.read_text(), f"forbidden /etc/rancher reference in {f}"

# 4. Guard against hardcoded secret assignments across node/, hosts/evo/, modules/nixos/.
import re
secret_re = re.compile(r'(?i)(initialPassword|hashedPassword|password|api[_-]?key|secret[_-]?key|bearer\s+[A-Za-z0-9._-]{16,})\s*=\s*"[^"]+"')
for check_dir in [root / "node", root / "hosts/evo", root / "modules/nixos"]:
    for f in check_dir.rglob("*"):
        if f.is_file():
            m = secret_re.search(f.read_text())
            assert m is None, f"potential hardcoded secret in {f}: {m.group(0)}"

print("ok: declarative invariants & zero-secret checks passed")
PY

echo "PASS: all hanzoai/os declarative module checks passed"
