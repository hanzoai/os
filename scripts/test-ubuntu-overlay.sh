#!/usr/bin/env bash
# scripts/test-ubuntu-overlay.sh — End-to-end validation for the Hanzo OS NixOS-on-Ubuntu overlay.
# Validates shell scripts (bash -n + shellcheck), flake.lock pinning, Ubuntu/DGX Home Manager profiles,
# isolated host-overlay apply/check/rollback/remove lifecycle, HIP-1414 alignment, zero forbidden legacy
# strings, and branding/privacy hygiene.
# License: MIT OR Apache-2.0
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "== hanzoai/os NixOS-on-Ubuntu overlay checks =="

# 1. Bash syntax and shellcheck on all Ubuntu overlay & session scripts
OVERLAY_SCRIPTS=(
  "installers/ubuntu/install.sh"
  "installers/ubuntu/apply-host-overlay.sh"
  "installers/ubuntu/rollback.sh"
  "installers/ubuntu/uninstall.sh"
  "installers/nixos/install.sh"
  "desktop/session/hanzo-session"
  "node/scripts/hanzo-build.sh"
  "scripts/test-ubuntu-overlay.sh"
)
for rel in "${OVERLAY_SCRIPTS[@]}"; do
  bash -n "${REPO_ROOT}/${rel}"
  echo "ok: bash -n ${rel}"
done

if command -v shellcheck >/dev/null 2>&1; then
  for rel in "${OVERLAY_SCRIPTS[@]}"; do
    shellcheck -S warning "${REPO_ROOT}/${rel}"
    echo "ok: shellcheck ${rel}"
  done
else
  echo "note: shellcheck unavailable; skipped lint"
fi

# 2. Dry-run installer matrix across all Ubuntu/DGX profiles (x86_64 & aarch64, CUDA & ROCm)
for prof in ubuntu dgx rocm cuda; do
  out="${TMP_DIR}/install-${prof}.log"
  bash "${REPO_ROOT}/installers/ubuntu/install.sh" --dry-run --profile "$prof" --host-overlay --r8127-stability > "$out"
  grep -q "release-25.05" "$out"
  grep -q "90-hanzo-os-overlay.conf" "$out"
  grep -q "90-hanzo-os-r8127.conf" "$out"
  grep -q "live hanzod, hanzo-vm, and K3s services will NOT be restarted" "$out"
  echo "ok: install.sh --dry-run --profile ${prof} --host-overlay"
done

bash "${REPO_ROOT}/installers/ubuntu/rollback.sh" --dry-run --host-overlay > "${TMP_DIR}/rollback.log"
grep -q "apply-host-overlay.sh --rollback" "${TMP_DIR}/rollback.log"
echo "ok: rollback.sh --dry-run --host-overlay"

env -u USER bash "${REPO_ROOT}/installers/ubuntu/uninstall.sh" --dry-run --host-overlay > "${TMP_DIR}/uninstall.log"
grep -q "apply-host-overlay.sh --remove" "${TMP_DIR}/uninstall.log"
echo "ok: uninstall.sh --dry-run --host-overlay"

# 3. Full isolated apply -> check -> idempotent re-apply -> rollback -> remove test on temp root
FAKE_ROOT="${TMP_DIR}/ubuntu-root"
FAKE_STATE="${TMP_DIR}/state"
mkdir -p "${FAKE_ROOT}/etc/sysctl.d" "${FAKE_STATE}"
printf '# pre-existing sentinel\n' > "${FAKE_ROOT}/etc/sysctl.d/90-hanzo-os-overlay.conf"

XDG_STATE_HOME="${FAKE_STATE}" bash "${REPO_ROOT}/installers/ubuntu/apply-host-overlay.sh" \
  --apply --root "${FAKE_ROOT}" --arch x86_64 --r8127-stability >/dev/null

XDG_STATE_HOME="${FAKE_STATE}" bash "${REPO_ROOT}/installers/ubuntu/apply-host-overlay.sh" \
  --check --root "${FAKE_ROOT}" --arch x86_64 --r8127-stability >/dev/null

# Verify critical production hardening keys in generated drop-ins
grep -q "vm.max_map_count = 1048576" "${FAKE_ROOT}/etc/sysctl.d/90-hanzo-os-overlay.conf"
grep -q "fs.inotify.max_user_watches = 1048576" "${FAKE_ROOT}/etc/sysctl.d/90-hanzo-os-overlay.conf"
grep -q "fs.file-max = 4194304" "${FAKE_ROOT}/etc/sysctl.d/90-hanzo-os-overlay.conf"
grep -q "net.ipv4.tcp_keepalive_time = 60" "${FAKE_ROOT}/etc/sysctl.d/90-hanzo-os-overlay.conf"
grep -q "LimitNOFILE=2097152" "${FAKE_ROOT}/etc/systemd/system/hanzod.service.d/90-hanzo-os-limits.conf"
grep -q "LimitNOFILE=2097152" "${FAKE_ROOT}/etc/systemd/system/hanzo.service.d/90-hanzo-os-limits.conf"
grep -q "LimitNOFILE=2097152" "${FAKE_ROOT}/etc/systemd/system/hanzo-vm.service.d/90-hanzo-os-limits.conf"
grep -q "DefaultLimitNOFILE=2097152" "${FAKE_ROOT}/etc/systemd/system.conf.d/90-hanzo-os-limits.conf"
grep -q "nofile 2097152" "${FAKE_ROOT}/etc/security/limits.d/90-hanzo-os-nofile.conf"
for unit in hanzod hanzo; do
  grep -qx "SupplementaryGroups=kvm" "${FAKE_ROOT}/etc/systemd/system/${unit}.service.d/90-hanzo-os-limits.conf"
done
grep -Fq "hanzod|hanzo-vm|sshd" "${FAKE_ROOT}/etc/systemd/system/earlyoom.service.d/90-hanzo-os.conf"
if grep -REq 'cloud-hypervisor|virtiofsd' "${FAKE_ROOT}/etc/systemd/system"; then
  echo "external VM runtime in overlay" >&2
  exit 1
fi
grep -q "gnome-shell" "${FAKE_ROOT}/etc/systemd/system/earlyoom.service.d/90-hanzo-os.conf"
grep -q "ManagedOOMPreference=avoid" "${FAKE_ROOT}/etc/systemd/system/hanzo-vm.slice"
grep -q "ManagedOOMMemoryPressure=kill" "${FAKE_ROOT}/etc/systemd/system/build.slice"
grep -q "w /sys/kernel/mm/lru_gen/enabled - - - - 7" "${FAKE_ROOT}/etc/tmpfiles.d/90-hanzo-os-mm.conf"
grep -q "options r8127 eee_enable=0 aspm=0" "${FAKE_ROOT}/etc/modprobe.d/90-hanzo-os-r8127.conf"
echo "ok: apply-host-overlay.sh x86_64 apply + check + hardening invariants"

# Verify rollback restores pre-existing file and removes newly created files
XDG_STATE_HOME="${FAKE_STATE}" bash "${REPO_ROOT}/installers/ubuntu/apply-host-overlay.sh" \
  --rollback --root "${FAKE_ROOT}" >/dev/null
grep -q "# pre-existing sentinel" "${FAKE_ROOT}/etc/sysctl.d/90-hanzo-os-overlay.conf"
[[ ! -f "${FAKE_ROOT}/etc/systemd/system/hanzo-vm.slice" ]]
echo "ok: apply-host-overlay.sh rollback restored pre-existing state cleanly"

# Verify aarch64 MGLRU=3 and clean --remove
XDG_STATE_HOME="${FAKE_STATE}" bash "${REPO_ROOT}/installers/ubuntu/apply-host-overlay.sh" \
  --apply --root "${FAKE_ROOT}" --arch aarch64 >/dev/null
grep -q "w /sys/kernel/mm/lru_gen/enabled - - - - 3" "${FAKE_ROOT}/etc/tmpfiles.d/90-hanzo-os-mm.conf"
XDG_STATE_HOME="${FAKE_STATE}" bash "${REPO_ROOT}/installers/ubuntu/apply-host-overlay.sh" \
  --remove --root "${FAKE_ROOT}" >/dev/null
[[ ! -f "${FAKE_ROOT}/etc/sysctl.d/90-hanzo-os-overlay.conf" ]]
[[ ! -f "${FAKE_ROOT}/etc/systemd/system/build.slice" ]]
echo "ok: apply-host-overlay.sh aarch64 MGLRU=3 + remove clean"

# 4. Flake lock pin consistency, HIP-1414 alignment, zero forbidden legacy strings, and privacy/branding guard
python3 - "${REPO_ROOT}" <<'PY'
import json, pathlib, re, sys

root = pathlib.Path(sys.argv[1])

# Verify flake.lock is valid JSON and home-manager pin matches installers/ubuntu/install.sh
lock = json.loads((root / "flake.lock").read_text(encoding="utf-8"))
hm_ref = lock["nodes"]["home-manager"]["original"]["ref"]
assert hm_ref == "release-25.05", f"unexpected home-manager ref: {hm_ref}"
install_sh = (root / "installers/ubuntu/install.sh").read_text(encoding="utf-8")
assert f'HOME_MANAGER_RELEASE="{hm_ref}"' in install_sh, "install.sh Home Manager release drift vs flake.lock"
assert "release-24.05" not in install_sh, "stale release-24.05 reference in installers/ubuntu/install.sh"

# Verify flake.nix exports all Ubuntu/DGX Home Manager profiles
flake = (root / "flake.nix").read_text(encoding="utf-8")
for attr in [
    "hanzo-ubuntu =",
    "hanzo-ubuntu-aarch64 =",
    "hanzo-ubuntu-rocm =",
    "hanzo-ubuntu-cuda =",
    "hanzo-ubuntu-cuda-aarch64 =",
    "hanzo-dgx =",
    "hanzo-dgx-x86_64 =",
]:
    assert attr in flake, f"missing {attr!r} in flake.nix"

# Verify Home Manager module aligns with native stack & HIP-1414 workspace boundaries
hm_mod = (root / "modules/home-manager/hanzo-desktop.nix").read_text(encoding="utf-8")
for needle in [
    'HANZO_VM_RUNTIME = "hanzo-vm"',
    'HANZO_VFS_PROVIDER = "hanzoai/vfs"',
    'HANZO_GPU_SCHEDULER = "hanzod"',
    "workspaceProfile",
    '"nvidia-cuda"',
    '"amd-rocm"',
    "LimitNOFILE = 2097152;",
    'ManagedOOMPreference = "avoid";',
]:
    assert needle in hm_mod, f"missing {needle!r} in modules/home-manager/hanzo-desktop.nix"

# Zero forbidden legacy references in NixOS / Home Manager / Ubuntu overlay layers
forbidden_re = re.compile(r"(?i)(kata-static|kata-containers|gvisor|s3-archive|zenlm\.org|amazonaws\.com|\baws\s+s3\b|9410[0-9]|\bMarket\s+St\b)")
scan_dirs = [
    root / "hosts/ubuntu",
    root / "hosts/dgx",
    root / "installers/ubuntu",
    root / "modules/home-manager",
    root / "modules/nixos",
    root / "modules/common",
    root / "node",
    root / "runtime",
    root / "desktop/session",
]
for d in scan_dirs:
    for f in d.rglob("*"):
        if not f.is_file():
            continue
        txt = f.read_text(encoding="utf-8", errors="replace")
        m = forbidden_re.search(txt)
        assert m is None, f"forbidden legacy/PII match {m.group(0)!r} in {f}"

# Ensure no out-of-band LLM daemon is enabled anywhere in overlay/modules
bad_enable_re = re.compile(r"(?i)(services\.(ollama|vllm)\.enable\s*=\s*true|ollama\s+serve|vllm\s+serve)")
for d in scan_dirs:
    for f in d.rglob("*"):
        if not f.is_file():
            continue
        txt = f.read_text(encoding="utf-8", errors="replace")
        m = bad_enable_re.search(txt)
        assert m is None, f"forbidden out-of-band LLM daemon {m.group(0)!r} in {f}"

# Verify canonical branding
readme = (root / "README.md").read_text(encoding="utf-8")
assert "Hanzo AI, Inc." in readme and "San Francisco, CA" in readme, "README.md missing canonical branding"

print("ok: flake.lock pins, HIP-1414 alignment, zero-legacy, and privacy checks passed")
PY

echo "PASS: all hanzoai/os NixOS-on-Ubuntu overlay checks passed"
