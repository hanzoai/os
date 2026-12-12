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
for sh_file in "$root/node/scripts/"*.sh; do
  [ -f "$sh_file" ] || continue
  bash -n "$sh_file"
  echo "ok: bash -n ${sh_file#$root/}"
done

# 2. Parse every .nix file with nix-instantiate --parse if Nix is present.
nix_files=(
  "$root/flake.nix"
  "$root/node/default.nix"
  "$root/node/grid.nix"
  "$root/node/host-hygiene.nix"
  "$root/node/accelerators.nix"
  "$root/node/native-services.nix"
  "$root/sandbox/default.nix"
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

# 4. Guard against hardcoded secret assignments across node/.
import re
secret_re = re.compile(r'(?i)(initialPassword|hashedPassword|password|api[_-]?key|secret[_-]?key|bearer\s+[A-Za-z0-9._-]{16,})\s*=\s*"[^"]+"')
for f in (root / "node").rglob("*"):
    if f.is_file():
        m = secret_re.search(f.read_text())
        assert m is None, f"potential hardcoded secret in {f}: {m.group(0)}"

print("ok: declarative invariants & zero-secret checks passed")
PY

echo "PASS: all hanzoai/os declarative module checks passed"
