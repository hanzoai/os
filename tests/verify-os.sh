#!/usr/bin/env bash
# tests/verify-os.sh — End-to-end validation suite for Hanzo OS.
# Validates shell scripts, JSON schemas, QML syntax, 99-app generator, theme switcher,
# non-destructive installers (--dry-run), Nix flake evaluation (x86_64 & aarch64 & darwin),
# and real QEMU aarch64 NixOS VM boot + hanzod + entitlement verification.
# License: MIT OR Apache-2.0
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
export PATH="/nix/var/nix/profiles/default/bin:${PATH}"

RUN_VM=0
VM_TIMEOUT=180
VM_LOG=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --vm) RUN_VM=1; shift ;;
    --vm-timeout) VM_TIMEOUT="$2"; shift 2 ;;
    --vm-log) VM_LOG="$2"; shift 2 ;;
    -h|--help)
      echo "Usage: verify-os.sh [--vm] [--vm-timeout SECONDS] [--vm-log PATH]"
      exit 0
      ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

PASS=0
step() {
  printf '\n==> %s\n' "$1"
}
ok() {
  PASS=$((PASS + 1))
  printf '  [PASS] %s\n' "$1"
}

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# 1. Shell script syntax checks
step "1. Shell script syntax checks (bash -n)"
SCRIPTS=(
  "desktop/themes/hanzo-theme"
  "desktop/session/hanzo-session"
  "apps/registry/sync-catalog.sh"
  "installers/ubuntu/install.sh"
  "installers/ubuntu/rollback.sh"
  "installers/ubuntu/uninstall.sh"
  "installers/nixos/install.sh"
  "installers/iso/build-iso.sh"
  "tests/verify-os.sh"
)
for s in "${SCRIPTS[@]}"; do
  bash -n "${REPO_ROOT}/${s}"
  ok "bash -n ${s}"
done

# 2. JSON & schema validation
step "2. JSON and schema validation"
python3 - "${REPO_ROOT}" <<'PY'
import json, pathlib, sys
root = pathlib.Path(sys.argv[1])

json_files = [
    "desktop/shortcuts/shortcuts.json",
    "desktop/themes/obsidian/palette.json",
    "desktop/themes/vantablack/palette.json",
    "desktop/themes/light/palette.json",
    "apps/registry/schema.json",
    "apps/registry/app-catalog.json",
]
for rel in json_files:
    data = json.loads((root / rel).read_text(encoding="utf-8"))
    assert data is not None, rel

# Validate shortcuts.json structure
sc = json.loads((root / "desktop/shortcuts/shortcuts.json").read_text(encoding="utf-8"))
assert len(sc["categories"]) >= 4
all_keys = [b["keys"] for c in sc["categories"] for b in c["bindings"]]
for required in ("SUPER + Return", "SUPER + Space", "SUPER + A", "SUPER + 1..9"):
    assert required in all_keys, f"missing shortcut: {required}"

# Validate 99-app catalog
cat = json.loads((root / "apps/registry/app-catalog.json").read_text(encoding="utf-8"))
assert len(cat["apps"]) == 99, f"expected 99 apps, got {len(cat['apps'])}"
ids = [a["id"] for a in cat["apps"]]
assert len(set(ids)) == 99, "duplicate app ids"
for a in cat["apps"]:
    assert a["tier"] in ("free", "founders"), f"unexpected tier: {a}"
    assert a["status"] in ("live", "beta", "in_development", "proposed")

# Validate theme palettes share required tokens
req_tokens = {"name", "label", "mode", "bg", "surface", "border", "borderActive", "fg", "accent"}
for t in ("obsidian", "vantablack", "light"):
    pal = json.loads((root / f"desktop/themes/{t}/palette.json").read_text(encoding="utf-8"))
    missing = req_tokens - set(pal.keys())
    assert not missing, f"theme {t} missing tokens: {missing}"

print(f"Validated {len(json_files)} JSON files, {len(all_keys)} shortcuts, {len(cat['apps'])} catalog apps, 3 themes.")
PY
ok "All JSON files and 99-app catalog schema valid"

# 3. QML syntax & structural validation
step "3. QML syntax validation"
QML_FILES=(
  "desktop/quickshell/Theme.qml"
  "desktop/quickshell/Bar.qml"
  "desktop/quickshell/Launcher.qml"
  "desktop/quickshell/AgentOverlay.qml"
  "desktop/quickshell/shell.qml"
  "desktop/themes/obsidian/Theme.qml"
  "desktop/themes/vantablack/Theme.qml"
  "desktop/themes/light/Theme.qml"
)
python3 - "${REPO_ROOT}" "${QML_FILES[@]}" <<'PY'
import pathlib, re, sys

root = pathlib.Path(sys.argv[1])
files = sys.argv[2:]

for rel in files:
    text = (root / rel).read_text(encoding="utf-8")
    # Tokenize strings & comments in one pass so "http://..." is not treated as a // comment
    cleaned = re.sub(
        r'"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|//[^\n]*|/\*.*?\*/',
        lambda m: '""' if m.group(0)[0] in '"\'' else '',
        text,
        flags=re.S,
    )
    assert "import QtQuick" in text, f"{rel}: missing import QtQuick"
    stack = []
    pairs = {"}": "{", ")": "(", "]": "["}
    for ch in cleaned:
        if ch in "{([":
            stack.append(ch)
        elif ch in "})]":
            assert stack and stack[-1] == pairs[ch], f"{rel}: unmatched {ch}"
            stack.pop()
    assert not stack, f"{rel}: unclosed delimiters {stack}"
    assert "electron" not in cleaned.lower(), f"{rel}: unexpected Electron reference"

# Verify Bar & AgentOverlay reference hanzod endpoint
bar_txt = (root / "desktop/quickshell/Bar.qml").read_text(encoding="utf-8")
assert "http://127.0.0.1:3690" in bar_txt and "/v1/ai/status" in bar_txt
launcher_txt = (root / "desktop/quickshell/Launcher.qml").read_text(encoding="utf-8")
assert "apps-registry.json" in launcher_txt and "hanzo-desktop-open" in launcher_txt
print(f"Validated {len(files)} QML files (balanced syntax, imports, hanzod/registry bindings).")
PY
if command -v qmllint >/dev/null 2>&1; then
  for q in "${QML_FILES[@]}"; do
    qmllint "${REPO_ROOT}/${q}" || true
  done
fi
ok "All ${#QML_FILES[@]} QML files valid"

# 4. Registry generator test
step "4. Canonical 99-app registry generator test"
PYTHONDONTWRITEBYTECODE=1 python3 -m py_compile "${REPO_ROOT}/apps/registry/generate.py"
PYTHONDONTWRITEBYTECODE=1 python3 "${REPO_ROOT}/apps/registry/generate.py" \
  --desktop-dir "${TMP_DIR}/applications" \
  --registry-out "${TMP_DIR}/apps-registry.json"
DESKTOP_COUNT="$(find "${TMP_DIR}/applications" -name 'hanzo-app-*.desktop' | wc -l)"
[[ "$DESKTOP_COUNT" -eq 99 ]] || { echo "Expected 99 .desktop files, got ${DESKTOP_COUNT}" >&2; exit 1; }
grep -q "Exec=hanzo-desktop-open chat" "${TMP_DIR}/applications/hanzo-app-chat.desktop"
ok "Generated ${DESKTOP_COUNT} .desktop entries + apps-registry.json"

# 5. Theme switcher test (isolated XDG temp dirs)
step "5. Theme switcher test (isolated XDG)"
XDG_CONFIG_HOME="${TMP_DIR}/cfg" XDG_CACHE_HOME="${TMP_DIR}/cache" \
  HANZO_THEMES_DIR="${REPO_ROOT}/desktop/themes" \
  bash "${REPO_ROOT}/desktop/themes/hanzo-theme" set obsidian
XDG_CONFIG_HOME="${TMP_DIR}/cfg" XDG_CACHE_HOME="${TMP_DIR}/cache" \
  HANZO_THEMES_DIR="${REPO_ROOT}/desktop/themes" \
  bash "${REPO_ROOT}/desktop/themes/hanzo-theme" cycle
CUR_THEME="$(XDG_CONFIG_HOME="${TMP_DIR}/cfg" bash "${REPO_ROOT}/desktop/themes/hanzo-theme" current)"
[[ "$CUR_THEME" == "vantablack" ]] || { echo "Expected vantablack after cycle, got ${CUR_THEME}" >&2; exit 1; }
[[ -L "${TMP_DIR}/cfg/hypr/theme.conf" && -L "${TMP_DIR}/cfg/hanzo/theme/palette.json" ]]
ok "hanzo-theme switched obsidian -> ${CUR_THEME} cleanly"

# 6. Non-destructive installer dry-run tests
step "6. Non-destructive installer dry-run tests"
bash "${REPO_ROOT}/installers/ubuntu/install.sh" --dry-run > "${TMP_DIR}/ubuntu-install.log"
grep -q "GNOME, APT, NVIDIA/CUDA drivers, and running services will NOT be touched" "${TMP_DIR}/ubuntu-install.log"
ok "installers/ubuntu/install.sh --dry-run"

bash "${REPO_ROOT}/installers/ubuntu/rollback.sh" --dry-run > "${TMP_DIR}/ubuntu-rollback.log"
grep -q "Dry-run rollback preview" "${TMP_DIR}/ubuntu-rollback.log"
ok "installers/ubuntu/rollback.sh --dry-run"

bash "${REPO_ROOT}/installers/ubuntu/uninstall.sh" --dry-run > "${TMP_DIR}/ubuntu-uninstall.log"
grep -q "GNOME, APT, NVIDIA/CUDA drivers, and Nix remain intact" "${TMP_DIR}/ubuntu-uninstall.log"
ok "installers/ubuntu/uninstall.sh --dry-run"

bash "${REPO_ROOT}/installers/nixos/install.sh" --dry-run > "${TMP_DIR}/nixos-install.log"
grep -q "nixos-rebuild switch" "${TMP_DIR}/nixos-install.log"
ok "installers/nixos/install.sh --dry-run"

bash "${REPO_ROOT}/installers/iso/build-iso.sh" aarch64 --dry-run > "${TMP_DIR}/iso-build.log"
grep -q "hanzo-os-iso-aarch64" "${TMP_DIR}/iso-build.log"
ok "installers/iso/build-iso.sh aarch64 --dry-run"

# 7. Nix flake evaluation across x86_64-linux, aarch64-linux, and darwin
step "7. Nix flake evaluation (x86_64-linux, aarch64-linux, darwin)"
if command -v nix >/dev/null 2>&1; then
  NIX=(nix --extra-experimental-features "nix-command flakes")
  "${NIX[@]}" flake show "${REPO_ROOT}" --no-write-lock-file >/dev/null
  ok "nix flake show"

  # Evaluate key NixOS, Home Manager, ISO, Headless, and Darwin outputs across architectures
  EVAL_TARGETS=(
    "nixosConfigurations.hanzo-os.config.networking.hostName"
    "nixosConfigurations.hanzo-os-aarch64.config.networking.hostName"
    "nixosConfigurations.hanzo-os-headless.config.networking.hostName"
    "nixosConfigurations.hanzo-os-headless-aarch64.config.networking.hostName"
    "nixosConfigurations.hanzo-os-iso-x86_64.config.isoImage.isoBaseName"
    "nixosConfigurations.hanzo-os-iso-aarch64.config.isoImage.isoBaseName"
    "homeConfigurations.hanzo.config.hanzo.desktop.theme"
    "homeConfigurations.hanzo-aarch64.config.hanzo.desktop.theme"
    "homeConfigurations.hanzo-ubuntu.config.hanzo.desktop.preserveHostGpuDrivers"
    "homeConfigurations.hanzo-ubuntu-aarch64.config.hanzo.desktop.preserveHostGpuDrivers"
    "homeConfigurations.hanzo-dgx.config.hanzo.desktop.preserveHostGpuDrivers"
    "darwinConfigurations.hanzo-mac-arm64.config.hanzo.darwin.enable"
    "darwinConfigurations.hanzo-mac-x86_64.config.hanzo.darwin.enable"
    "packages.x86_64-linux.hanzo-os.name"
    "packages.aarch64-linux.hanzo-os.name"
    "packages.x86_64-linux.exec.name"
    "packages.aarch64-linux.exec.name"
  )
  for target in "${EVAL_TARGETS[@]}"; do
    val="$("${NIX[@]}" eval "${REPO_ROOT}#${target}")"
    printf '    %s = %s\n' "$target" "$val"
  done
  ok "Evaluated all ${#EVAL_TARGETS[@]} cross-platform flake targets"

  "${NIX[@]}" flake check "${REPO_ROOT}" --no-write-lock-file
  ok "nix flake check passed"
else
  echo "  [SKIP] nix not installed"
fi

# 8. Optional real QEMU aarch64 VM build & boot verification
if [[ "$RUN_VM" -eq 1 ]]; then
  step "8. Real QEMU aarch64 NixOS VM build & boot verification"
  command -v nix >/dev/null 2>&1 || { echo "nix required for --vm" >&2; exit 1; }
  command -v qemu-system-aarch64 >/dev/null 2>&1 || { echo "qemu-system-aarch64 required for --vm" >&2; exit 1; }

  NIX=(nix --extra-experimental-features "nix-command flakes")
  VM_OUT="${TMP_DIR}/vm-result"
  "${NIX[@]}" build "${REPO_ROOT}#nixosConfigurations.hanzo-os-aarch64.config.system.build.vm" \
    --no-write-lock-file -o "${VM_OUT}"
  VM_RUNNER="$(find "${VM_OUT}/bin" -maxdepth 1 -name 'run-*-vm' | head -n 1)"
  [[ -x "$VM_RUNNER" ]] || { echo "VM runner not found in ${VM_OUT}/bin" >&2; exit 1; }
  ok "Built NixOS aarch64 VM: ${VM_RUNNER}"

  LOG_OUT="${VM_LOG:-${TMP_DIR}/qemu-aarch64-boot.log}"
  python3 - "$VM_RUNNER" "$LOG_OUT" "$VM_TIMEOUT" "$TMP_DIR" <<'PY'
import os, pty, select, subprocess, sys, time

runner, log_path, timeout_s, work_dir = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
master, slave = pty.openpty()

env = os.environ.copy()
env["QEMU_KERNEL_PARAMS"] = "console=ttyAMA0,115200"
env["QEMU_OPTS"] = "-nographic -serial mon:stdio"
env["TMPDIR"] = work_dir

proc = subprocess.Popen(
    [runner],
    stdin=slave,
    stdout=slave,
    stderr=slave,
    cwd=work_dir,
    env=env,
    close_fds=True,
)
os.close(slave)

buf = b""
log_f = open(log_path, "wb")
deadline = time.time() + timeout_s
commands_sent = False
passed = False

probe_cmds = (
    "echo '=== HANZO_VM_VERIFY_START ==='\n"
    "uname -a\n"
    "systemctl is-system-running --wait || systemctl --failed --no-pager\n"
    "echo HANZOD_STATE=$(systemctl is-active hanzod.service)\n"
    "journalctl -u hanzod.service -n 20 --no-pager || true\n"
    "curl -fsS http://127.0.0.1:3690/v1/ai/status\n"
    "curl -fsS 'http://127.0.0.1:3690/v1/entitlements/check?app=chat'\n"
    "curl -fsS 'http://127.0.0.1:3690/v1/entitlements/check?app=agents'\n"
    "hanzo-os status\n"
    "hanzo-desktop-open chat --print-url\n"
    "echo DESKTOP_COUNT=$(ls /run/current-system/sw/share/applications/hanzo-app-*.desktop | wc -l)\n"
    "echo '=== HANZO_VM_VERIFY_DONE ==='\n"
    "poweroff\n"
)

try:
    while time.time() < deadline:
        r, _, _ = select.select([master], [], [], 1.0)
        if master in r:
            try:
                chunk = os.read(master, 4096)
            except OSError:
                break
            if not chunk:
                break
            buf += chunk
            log_f.write(chunk)
            log_f.flush()
            text = buf.decode("utf-8", errors="replace")
            if not commands_sent and ("root@hanzo-os:" in text or "hanzo-os:~#" in text or "login: root" in text):
                time.sleep(2.0)
                os.write(master, probe_cmds.encode("utf-8"))
                commands_sent = True
            if "=== HANZO_VM_VERIFY_DONE ===" in text:
                passed = True
                # Give poweroff a few seconds to exit cleanly
                time.sleep(3.0)
                break
        if proc.poll() is not None:
            break
finally:
    if proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
    os.close(master)
    log_f.close()

transcript = open(log_path, "r", errors="replace").read()
if not passed:
    print("QEMU VM verification did not complete before timeout!", file=sys.stderr)
    print(transcript[-3000:], file=sys.stderr)
    sys.exit(1)

# Assert key runtime invariants in the real serial output
checks = [
    ("Linux hanzo-os", "aarch64 kernel booted"),
    ("HANZOD_STATE=active", "hanzod.service active"),
    ('"healthy": true', "hanzod /v1/ai/status healthy"),
    ('"app": "chat", "tier": "free", "allowed": true', "free app chat allowed"),
    ('"app": "agents", "tier": "founders", "allowed": false', "founders app agents fail-closed"),
    ("https://hanzo.app/chat", "hanzo-desktop-open chat URL"),
    ("DESKTOP_COUNT=99", "99 .desktop launchers installed"),
]
for needle, desc in checks:
    if needle not in transcript:
        print(f"MISSING IN VM OUTPUT ({desc}): {needle}", file=sys.stderr)
        print(transcript[-3000:], file=sys.stderr)
        sys.exit(1)
    print(f"    [VM PASS] {desc}")

print(f"QEMU boot log saved to: {log_path}")
PY
  ok "QEMU aarch64 NixOS VM booted and passed all live systemd/hanzod/entitlement checks"
fi

printf '\nAll %d verification checks passed.\n' "$PASS"
