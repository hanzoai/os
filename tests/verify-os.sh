#!/usr/bin/env bash
# tests/verify-os.sh — End-to-end validation suite for Hanzo OS.
# Validates shell scripts, JSON schemas, QML syntax, 99-app generator, theme switcher,
# non-destructive installers (--dry-run), Nix flake evaluation (x86_64 & aarch64 & darwin),
# and real QEMU aarch64 Hanzo OS VM boot + hanzod + entitlement verification.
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
trap 'chmod -R u+w "$TMP_DIR" 2>/dev/null || true; rm -rf "$TMP_DIR"' EXIT

# 1. Shell script syntax checks
step "1. Shell script syntax checks (bash -n)"
SCRIPTS=(
  "desktop/themes/hanzo-theme"
  "desktop/session/hanzo-session"
  "apps/registry/sync-catalog.sh"
  "apps/registry/generate.sh"
  "apps/registry/qualify-99.sh"
  "installers/linux/install.sh"
  "installers/linux/apply-host-overlay.sh"
  "installers/linux/rollback.sh"
  "installers/linux/uninstall.sh"
  "installers/native/install.sh"
  "installers/migrate-evo-hanzo-os.sh"
  "installers/iso/build-iso.sh"
  "node/scripts/hanzo-build.sh"
  "node/scripts/hanzo-win-ondemand.sh"
  "tests/verify-os.sh"
  "tests/verify-standby-inference.sh"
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
assert "http://127.0.0.1:3695" in bar_txt and "/v1/ai/status" in bar_txt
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

# 4. Registry generator & qualification matrix test
step "4. Canonical 99-app registry generator & qualification matrix test"
bash "${REPO_ROOT}/apps/registry/generate.sh" \
  --desktop-dir "${TMP_DIR}/applications" \
  --registry-out "${TMP_DIR}/apps-registry.json"
DESKTOP_COUNT="$(find "${TMP_DIR}/applications" -name 'hanzo-app-*.desktop' | wc -l)"
[[ "$DESKTOP_COUNT" -eq 99 ]] || { echo "Expected 99 .desktop files, got ${DESKTOP_COUNT}" >&2; exit 1; }
grep -q "Exec=hanzo-desktop-open chat" "${TMP_DIR}/applications/hanzo-app-chat.desktop"
ok "Generated ${DESKTOP_COUNT} .desktop entries + apps-registry.json"

bash "${REPO_ROOT}/apps/registry/qualify-99.sh" \
  --out "${TMP_DIR}/qualification-matrix.json"
diff -u "${REPO_ROOT}/apps/registry/qualification-matrix.json" "${TMP_DIR}/qualification-matrix.json"
ok "Verified apps/registry/qualification-matrix.json matches qualify-99.sh output"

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
bash "${REPO_ROOT}/installers/linux/install.sh" --dry-run > "${TMP_DIR}/linux-install.log"
grep -q "GNOME, host system packages, NVIDIA/CUDA/ROCm drivers, and running services will NOT be touched" "${TMP_DIR}/linux-install.log"
ok "installers/linux/install.sh --dry-run"

bash "${REPO_ROOT}/installers/linux/apply-host-overlay.sh" --dry-run > "${TMP_DIR}/linux-host-overlay.log"
grep -q "90-hanzo-os-overlay.conf" "${TMP_DIR}/linux-host-overlay.log"
ok "installers/linux/apply-host-overlay.sh --dry-run"

bash "${REPO_ROOT}/installers/linux/rollback.sh" --dry-run > "${TMP_DIR}/linux-rollback.log"
grep -q "Dry-run rollback preview" "${TMP_DIR}/linux-rollback.log"
ok "installers/linux/rollback.sh --dry-run"

bash "${REPO_ROOT}/installers/linux/uninstall.sh" --dry-run > "${TMP_DIR}/linux-uninstall.log"
grep -q "GNOME, host system packages, NVIDIA/CUDA/ROCm drivers, and Nix remain intact" "${TMP_DIR}/linux-uninstall.log"
ok "installers/linux/uninstall.sh --dry-run"

bash "${REPO_ROOT}/installers/native/install.sh" --dry-run > "${TMP_DIR}/native-install.log"
grep -q "nixos-rebuild switch" "${TMP_DIR}/native-install.log"
ok "installers/native/install.sh --dry-run"

bash "${REPO_ROOT}/installers/migrate-evo-hanzo-os.sh" > "${TMP_DIR}/evo-migrate.log"
grep -q "DRY-RUN" "${TMP_DIR}/evo-migrate.log"
grep -q "nixos-install --root /mnt --flake" "${TMP_DIR}/evo-migrate.log"
ok "installers/migrate-evo-hanzo-os.sh (default dry-run)"

bash "${REPO_ROOT}/installers/iso/build-iso.sh" aarch64 --dry-run > "${TMP_DIR}/iso-build.log"
grep -q "hanzo-os-iso-aarch64" "${TMP_DIR}/iso-build.log"
ok "installers/iso/build-iso.sh aarch64 --dry-run"

# 6b. Nix syntax parse checks & perf-io / hanzo-vfs / cluster-vm invariants
step "6b. Nix parse checks & perf-io / hanzo-vfs / cluster-vm invariants"
NIX_COUNT=0
while IFS= read -r -d '' nf; do
  NIX_COUNT=$((NIX_COUNT + 1))
  if command -v nix-instantiate >/dev/null 2>&1; then
    nix-instantiate --parse "$nf" >/dev/null
  fi
done < <(find "${REPO_ROOT}" -name '*.nix' -not -path '*/.git/*' -print0 | sort -z)
if command -v nix-instantiate >/dev/null 2>&1; then
  ok "nix-instantiate --parse passed on all ${NIX_COUNT} .nix files"
else
  echo "  [SKIP] nix-instantiate unavailable (${NIX_COUNT} .nix files discovered)"
fi

python3 - "${REPO_ROOT}" <<'PY'
import pathlib, re, sys

root = pathlib.Path(sys.argv[1])
perf_io = (root / "modules/system/perf-io.nix").read_text(encoding="utf-8")
cluster_vm = (root / "modules/system/cluster-vm.nix").read_text(encoding="utf-8")

# Required SOTA perf-io, git, compile, and unified hanzo-vfs invariants
required_perf_io = [
    'KERNEL=="nvme*n*"',
    'KERNEL=="vd*"',
    'ATTR{queue/scheduler}="none"',
    'ATTR{queue/nr_requests}=',
    'ATTR{queue/nomerges}=',
    'ATTR{queue/read_ahead_kb}=',
    'if cfg.profile == "database" then 128 else 1024',
    '"kernel.io_uring_disabled"',
    '"fs.aio-max-nr"',
    '"fs.file-max"',
    '"fs.inotify.max_user_watches"',
    '"fs.inotify.max_user_instances"',
    '"noatime" "nodiratime" "lazytime"',
    'zramSwap',
    'default = "zstd"',
    'default = 50;',
    '"vm.swappiness"',
    '"vm.vfs_cache_pressure"',
    '"vm.dirty_background_ratio"',
    '"vm.dirty_ratio"',
    '"vm.dirty_expire_centisecs"',
    '"vm.dirty_writeback_centisecs"',
    '"vm.max_map_count"',
    'transparent_hugepage=',
    '/sys/kernel/mm/lru_gen/enabled',
    'systemd.services.hanzo-mglru',
    '"net.core.default_qdisc"',
    'default = "fq"',
    '"net.ipv4.tcp_congestion_control"',
    'default = "bbr"',
    '"net.ipv4.tcp_fastopen"',
    '"net.ipv4.tcp_tw_reuse"',
    '"net.core.somaxconn"',
    '"net.core.netdev_max_backlog"',
    '"net.core.rmem_max"',
    '"net.core.wmem_max"',
    '"net.ipv4.tcp_rmem"',
    '"net.ipv4.tcp_wmem"',
    '"net.netfilter.nf_conntrack_max"',
    'environment.etc."gitconfig"',
    'fsmonitor = true',
    'untrackedCache = true',
    'manyFiles = true',
    'commitGraph = true',
    'writeCommitGraph = true',
    'preloadIndex = true',
    'threads = 0',
    'version = 2',
    'version = HTTP/2',
    'environment.etc."profile.d/hanzo-build-perf.sh"',
    'pkgs.mold',
    'pkgs.lld',
    'pkgs.sccache',
    'https://s3.zt:18901',
    '/var/cache/hanzo-vfs/sccache',
    'GOCACHE',
    'GOMODCACHE',
    'CARGO_HOME',
    'BUN_INSTALL_CACHE_DIR',
    '/run/hanzo-build',
    'fsType = "tmpfs"',
    'options.hanzo.vfs',
    'default = "zap://s3-ha.zt"',
    'default = "/etc/hanzo/pki/ca.crt"',
    'default = "verify-full"',
    'default = "/var/cache/hanzo-vfs"',
    'default = "/var/lib/hanzo/vfs-journal"',
    'systemd.services.hanzo-vfs',
    'exec "$BIN" serve',
    '--sslmode="${vfsCfg.sslMode}"',
    '--ca-cert="${vfsCfg.caCert}"',
]
for needle in required_perf_io:
    assert needle in perf_io, f"missing {needle!r} in modules/system/perf-io.nix"

# Zero insecure TLS / plaintext ZAP / Rancher / Debian leaks in perf-io.nix and cluster-vm.nix
forbidden_perf_io = [
    "insecure-skip-tls-verify",
    "sslmode=disable",
    "zap+tcp://",
    "/etc/rancher",
    "/var/lib/rancher",
    "X25519MLKEM768",
]
for bad in forbidden_perf_io:
    assert bad not in perf_io, f"forbidden {bad!r} in modules/system/perf-io.nix"
    assert bad not in cluster_vm, f"forbidden {bad!r} in modules/system/cluster-vm.nix"

assert not re.search(r'(?i)\b(rancher|debian)\b', perf_io), "third-party Rancher/Debian leak in perf-io.nix"
assert not re.search(r'(?i)\b(rancher|debian)\b', cluster_vm), "third-party Rancher/Debian leak in cluster-vm.nix"
assert "http://" not in perf_io, "literal plaintext http:// URL forbidden in perf-io.nix"

# cluster-vm.nix must import and enable perf-io.nix and hanzo.vfs
for needle in ["./perf-io.nix", "hanzo.perfIo.enable", "hanzo.vfs", "caCert = lib.mkDefault cfg.caCertFile;"]:
    assert needle in cluster_vm, f"missing {needle!r} in modules/system/cluster-vm.nix"
PY
ok "Verified perf-io.nix (io_uring, BBR, ZRAM, MGLRU, mold/lld/sccache, /etc/gitconfig, Pure-PQ hanzo-vfs) & zero insecure TLS / Rancher leaks"

# 7. Nix flake evaluation across x86_64-linux, aarch64-linux, and darwin
step "7. Nix flake evaluation (x86_64-linux, aarch64-linux, darwin)"
if command -v nix >/dev/null 2>&1 && nix --extra-experimental-features "nix-command flakes" store info >/dev/null 2>&1; then
  NIX=(nix --extra-experimental-features "nix-command flakes")
  "${NIX[@]}" flake show "${REPO_ROOT}" --no-write-lock-file >/dev/null
  ok "nix flake show"

  # Evaluate key Hanzo OS system, Home Manager, ISO, Headless, and Darwin outputs across architectures
  EVAL_TARGETS=(
    "nixosConfigurations.hanzo-os.config.networking.hostName"
    "nixosConfigurations.hanzo-os.config.system.nixos.distroName"
    "nixosConfigurations.hanzo-os.config.system.nixos.distroId"
    "nixosConfigurations.evo.config.networking.hostName"
    "nixosConfigurations.evo.config.hanzo.os.kube.enable"
    "nixosConfigurations.evo.config.hanzo.os.apps99.enable"
    "nixosConfigurations.evo.config.hanzo.os.gnome.enable"
    "nixosConfigurations.evo.config.hanzo.tuning.enable"
    "nixosConfigurations.evo.config.hanzo.tuning.winOndemand.enable"
    "nixosConfigurations.hanzo-os-van.config.hanzo.tuning.enable"
    "nixosConfigurations.hanzo-os-aarch64.config.networking.hostName"
    "nixosConfigurations.hanzo-os-headless.config.networking.hostName"
    "nixosConfigurations.hanzo-os-headless-aarch64.config.networking.hostName"
    "nixosConfigurations.hanzo-os-cluster-vm-x86_64.config.hanzo.clusterVm.ociMirrorEndpoint"
    "nixosConfigurations.hanzo-os-cluster-vm-x86_64.config.hanzo.clusterVm.quasarZapEndpoint"
    "nixosConfigurations.hanzo-os-cluster-vm-x86_64.config.hanzo.clusterVm.caCertFile"
    "nixosConfigurations.hanzo-os-cluster-vm-x86_64.config.hanzo.clusterVm.caBundleFile"
    "nixosConfigurations.hanzo-os-cluster-vm-x86_64.config.hanzo.perfIo.enable"
    "nixosConfigurations.hanzo-os-cluster-vm-x86_64.config.hanzo.vfs.endpoint"
    "nixosConfigurations.hanzo-os-cluster-vm-x86_64.config.hanzo.vfs.caCert"
    "nixosConfigurations.hanzo-os-cluster-vm-aarch64.config.hanzo.clusterVm.ociMirrorEndpoint"
    "nixosConfigurations.hanzo-os-cluster-vm-aarch64.config.hanzo.clusterVm.quasarZapEndpoint"
    "nixosConfigurations.hanzo-os-cluster-vm-aarch64.config.hanzo.clusterVm.caCertFile"
    "nixosConfigurations.hanzo-os-cluster-vm-aarch64.config.hanzo.perfIo.enable"
    "nixosConfigurations.hanzo-os-cluster-vm-aarch64.config.hanzo.vfs.endpoint"
    "nixosConfigurations.hanzo-os-iso-x86_64.config.isoImage.isoBaseName"
    "nixosConfigurations.hanzo-os-iso-aarch64.config.isoImage.isoBaseName"
    "homeConfigurations.hanzo.config.hanzo.desktop.theme"
    "homeConfigurations.hanzo-aarch64.config.hanzo.desktop.theme"
    "homeConfigurations.hanzo-linux.config.hanzo.desktop.preserveHostGpuDrivers"
    "homeConfigurations.hanzo-linux-aarch64.config.hanzo.desktop.preserveHostGpuDrivers"
    "homeConfigurations.hanzo-linux-rocm.config.hanzo.desktop.accelerator"
    "homeConfigurations.hanzo-linux-cuda.config.hanzo.desktop.accelerator"
    "homeConfigurations.hanzo-linux-cuda-aarch64.config.hanzo.desktop.accelerator"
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

  neg_asserts="$("${NIX[@]}" eval --json --apply '
    vm:
      let
        badHttp = vm.extendModules {
          modules = [{
            hanzo.clusterVm = {
              ociMirrorEndpoint = "http://oci.zt";
              iamIssuer = "http://hanzo.id";
              vmZapEndpoint = "unix:///run/containerd/containerd.sock";
              quasarZapEndpoint = "http://127.0.0.1:2379";
            };
          }];
        };
        badSvcCluster = vm.extendModules {
          modules = [{
            hanzo.clusterVm.ociMirrorEndpoint = "https://git-ha.hanzo.svc.cluster.local:3031";
          }];
        };
        badHanzoSvc = vm.extendModules {
          modules = [{
            hanzo.clusterVm.ociMirrorEndpoint = "https://git.hanzo.svc:3031";
          }];
        };
        goodGitZt = vm.extendModules {
          modules = [{
            hanzo.clusterVm.ociMirrorEndpoint = "https://git.zt";
          }];
        };
        badVfs = vm.extendModules {
          modules = [{
            hanzo.vfs.endpoint = "https://s3.hanzo.svc.cluster.local:18901";
            hanzo.perfIo.build.sccacheEndpoint = "http://s3.zt:18901";
          }];
        };
        failed = cfg: builtins.map (x: x.message) (builtins.filter (x: !x.assertion) cfg.config.assertions);
      in {
        http = failed badHttp;
        svcCluster = failed badSvcCluster;
        hanzoSvc = failed badHanzoSvc;
        goodGitZt = failed goodGitZt;
        badVfs = failed badVfs;
      }
  ' "${REPO_ROOT}#nixosConfigurations.hanzo-os-cluster-vm-x86_64")"
  echo "$neg_asserts" | grep -Fq "Plaintext http:// OCI mirror endpoints are forbidden; use Pure-PQ TLS 1.3 https://"
  echo "$neg_asserts" | grep -Fq "Plaintext http:// IAM issuer is forbidden; use https://"
  echo "$neg_asserts" | grep -Fq "vmZapEndpoint must use unified zap:// (zap:///path.sock for UDS or zap://*.zt)"
  echo "$neg_asserts" | grep -Fq "quasarZapEndpoint must use unified zap:// (zap://*.zt, implicit :9999)"
  echo "$neg_asserts" | grep -Fq "hanzo.vfs.endpoint must use Pure-PQ ZAP over native Hanzo ZT"
  echo "$neg_asserts" | grep -Fq "hanzo.perfIo.build.sccacheEndpoint must use Pure-PQ TLS 1.3 over native Hanzo ZT"
  python3 -c '
import json, sys
d = json.loads(sys.argv[1])
zt_msg = "ociMirrorEndpoint must use native Hanzo ZT Pure-PQ TLS 1.3 (https://*.zt, default https://oci.zt); .svc.cluster.local and .hanzo.svc DNS are forbidden"
assert zt_msg in d["svcCluster"], d
assert zt_msg in d["hanzoSvc"], d
assert d["goodGitZt"] == [], d
' "$neg_asserts"
  ok "Verified Pure-PQ TLS 1.3, native .zt (rejecting .svc.cluster.local/.hanzo.svc), and native ZAP NixOS assertions"

  "${NIX[@]}" flake check "${REPO_ROOT}" --no-write-lock-file
  ok "nix flake check passed"
else
  echo "  [SKIP] nix daemon unavailable"
fi

# 8. Optional real QEMU VM build & boot verification (aarch64 or x86_64)
if [[ "$RUN_VM" -eq 1 ]]; then
  HOST_ARCH="$(uname -m)"
  if [[ "$HOST_ARCH" == "aarch64" ]]; then
    VM_FLAKE_TARGET="hanzo-os-aarch64"
    QEMU_BIN="qemu-system-aarch64"
    SERIAL_PARAM="console=ttyAMA0,115200"
    EXTRA_QEMU_OPTS="-cpu host,sve=off,pauth=off"
  elif [[ "$HOST_ARCH" == "x86_64" ]]; then
    VM_FLAKE_TARGET="hanzo-os"
    QEMU_BIN="qemu-system-x86_64"
    SERIAL_PARAM="console=ttyS0,115200"
    EXTRA_QEMU_OPTS=""
  else
    echo "Unsupported VM host arch: $HOST_ARCH" >&2
    exit 1
  fi

  step "8. Real QEMU ${HOST_ARCH} Hanzo OS VM build & graphical/runtime verification"
  command -v nix >/dev/null 2>&1 || { echo "nix required for --vm" >&2; exit 1; }
  command -v "${QEMU_BIN}" >/dev/null 2>&1 || { echo "${QEMU_BIN} required for --vm" >&2; exit 1; }

  ARTIFACTS_DIR="${REPO_ROOT}/tests/artifacts"
  mkdir -p "${ARTIFACTS_DIR}"

  NIX=(nix --extra-experimental-features "nix-command flakes")
  VM_OUT="${ARTIFACTS_DIR}/vm-result-${HOST_ARCH}"
  "${NIX[@]}" build "${REPO_ROOT}#nixosConfigurations.${VM_FLAKE_TARGET}.config.system.build.vm" \
    --no-write-lock-file -o "${VM_OUT}"
  VM_RUNNER="$(find "${VM_OUT}/bin" -maxdepth 1 -name 'run-*-vm' | head -n 1)"
  [[ -x "$VM_RUNNER" ]] || { echo "VM runner not found in ${VM_OUT}/bin" >&2; exit 1; }
  ok "Built Hanzo OS ${HOST_ARCH} graphical VM: ${VM_RUNNER}"

  LOG_OUT="${VM_LOG:-${ARTIFACTS_DIR}/qemu-${HOST_ARCH}-boot.log}"
  JSON_OUT="${ARTIFACTS_DIR}/vm-results-${HOST_ARCH}.json"
  PNG_OUT="${ARTIFACTS_DIR}/hanzo-desktop-${HOST_ARCH}.png"
  python3 - "$VM_RUNNER" "$LOG_OUT" "$JSON_OUT" "$PNG_OUT" "$VM_TIMEOUT" "$TMP_DIR" "$SERIAL_PARAM" "$EXTRA_QEMU_OPTS" <<'PY'
import base64, json, os, pty, re, select, subprocess, sys, time

runner, log_path, json_path, png_path, timeout_s, work_dir, serial_param, extra_qemu_opts = (
    sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], int(sys.argv[5]), sys.argv[6], sys.argv[7], sys.argv[8]
)
master, slave = pty.openpty()

env = os.environ.copy()
env["QEMU_KERNEL_PARAMS"] = serial_param
env["QEMU_OPTS"] = f"-vnc 127.0.0.1:0 -serial mon:stdio {extra_qemu_opts}".strip()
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
verify_done = False

guest_script = r'''cat <<'EOF' > /tmp/hanzo-guest-verify.py
import json, os, subprocess, time, urllib.error, urllib.request

def run(cmd, timeout=15):
    try:
        p = subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout.strip(), p.stderr.strip()
    except subprocess.TimeoutExpired:
        return 124, "", f"timeout after {timeout}s"

# Wait up to 25s for Hyprland + quickshell + hanzod + hanzo-appd
hypr_ok = False
qs_ok = False
for _ in range(25):
    rc1, out1, _ = run("pgrep -x Hyprland || pgrep -f '[H]yprland'")
    rc2, out2, _ = run("pgrep -f '[q]uickshell'")
    if rc1 == 0 and rc2 == 0:
        hypr_ok = True
        qs_ok = True
        break
    time.sleep(1)

opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))

def http_get(url):
    with opener.open(url, timeout=5) as r:
        return r.status, r.read().decode("utf-8", errors="replace")

def http_post(url, body):
    req = urllib.request.Request(
        url, data=json.dumps(body).encode(), headers={"Content-Type": "application/json"}, method="POST"
    )
    try:
        with opener.open(req, timeout=10) as r:
            return r.status, r.read().decode("utf-8", errors="replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", errors="replace")

# Wait for hanzod (:3690) and hanzo-appd (:3695) to be reachable
for _ in range(20):
    try:
        r1, _ = http_get("http://127.0.0.1:3690/healthz")
        r2, _ = http_get("http://127.0.0.1:3695/healthz")
        if r1 == 200 and r2 == 200:
            break
    except Exception:
        time.sleep(0.5)

_, uname, _ = run("uname -a")
_, hanzod_state, _ = run("systemctl is-active hanzod.service")
_, appd_state, _ = run("systemctl is-active hanzo-appd.service")
_, hanzod_ver, _ = run("hanzod --version || true")
try:
    hanzod_rc, hanzod_health = http_get("http://127.0.0.1:3690/healthz")
    ai_rc, ai_raw = http_get("http://127.0.0.1:3695/v1/ai/status")
except Exception as exc:
    _, j_out, _ = run("journalctl -u hanzod.service -u hanzo-appd.service -n 40 --no-pager")
    print("DIAG_JOURNAL:\n" + j_out)
    raise
ai_status = json.loads(ai_raw)

# Negative test: no inference engine running -> must fail closed with 503
chat_no_engine_rc, chat_no_engine_raw = http_post(
    "http://127.0.0.1:3695/v1/chat/completions",
    {"model": "nonexistent-local-model", "messages": [{"role": "user", "content": "ping"}]},
)

# Local bundle install + serve test
inst_rc, inst_raw = http_post("http://127.0.0.1:3695/v1/apps/install", {"app": "chat"})
ent_chat_rc, ent_chat_raw = http_get("http://127.0.0.1:3695/v1/entitlements/check?app=chat")
ent_agents_rc, ent_agents_raw = http_get("http://127.0.0.1:3695/v1/entitlements/check?app=agents")
app_html_rc, app_html = http_get("http://127.0.0.1:3695/apps/chat/")

open_chat_rc, open_chat_out, _ = run("hanzo-desktop-open chat --print-url")
open_agents_rc, _, open_agents_err = run("hanzo-desktop-open agents --print-url")
_, desktop_count_s, _ = run("ls /run/current-system/sw/share/applications/hanzo-app-*.desktop | wc -l")

# Capture real Wayland screenshot from user hanzo's Hyprland session
_, hanzo_uid, _ = run("id -u hanzo")
_, wayland_sock, _ = run(f"ls /run/user/{hanzo_uid}/wayland-[0-9] 2>/dev/null | head -n1 | xargs -r basename")
wayland_disp = wayland_sock or "wayland-1"
_, hypr_sig, _ = run(f"ls /run/user/{hanzo_uid}/hypr 2>/dev/null | head -n1")
time.sleep(2)
shot_rc, shot_out, shot_err = run(
    f"runuser -u hanzo -- env XDG_RUNTIME_DIR=/run/user/{hanzo_uid} WAYLAND_DISPLAY={wayland_disp} HYPRLAND_INSTANCE_SIGNATURE={hypr_sig} sh -c 'hyprctl dispatch exec \"grim /tmp/hanzo-desktop.png\" && sleep 2 && test -s /tmp/hanzo-desktop.png'",
    timeout=15,
)
shot_b64 = ""
if shot_rc == 0 and os.path.isfile("/tmp/hanzo-desktop.png"):
    import base64
    shot_b64 = base64.b64encode(open("/tmp/hanzo-desktop.png", "rb").read()).decode("ascii")

_, ps_after, _ = run("ps -ef | grep -E 'Hypr|quick' | grep -v grep || true")
_, qs_log, _ = run("cat /tmp/quickshell.log 2>&1 || true")
_, mons, _ = run(f"runuser -u hanzo -- env XDG_RUNTIME_DIR=/run/user/{hanzo_uid} WAYLAND_DISPLAY={wayland_disp} HYPRLAND_INSTANCE_SIGNATURE={hypr_sig} hyprctl monitors 2>&1 || true")
diag_info = {"shot_rc": shot_rc, "shot_err": shot_err, "wayland_disp": wayland_disp, "hypr_sig": hypr_sig, "ps_after": ps_after, "monitors": mons, "qs_log": qs_log}
if not (hypr_ok and qs_ok and shot_rc == 0):
    _, diag_info["greetd_journal"], _ = run("journalctl -u greetd.service -n 30 --no-pager")
    _, diag_info["session_log"], _ = run("cat /tmp/hanzo-session.log 2>&1 || true")
    _, diag_info["quickshell_log"], _ = run("cat /tmp/quickshell.log 2>&1 || true")
    _, diag_info["drm_devs"], _ = run("ls -la /dev/dri /run/user/1000 2>&1 || true")
    _, diag_info["hypr_logs"], _ = run("sed -n '45,100p' $(ls /home/hanzo/.cache/hyprland/hyprlandCrashReport*.txt 2>/dev/null | head -n1) 2>&1 || true")
    _, diag_info["ps_desktop"], _ = run("ps -ef | grep -E 'Hypr|quick|greet|hanzo-session' | grep -v grep || true")
    _, diag_info["qs_cfg"], _ = run("ls -la /home/hanzo/.config/hypr /home/hanzo/.config/quickshell/hanzo 2>&1 || true")
    _, diag_info["hyprctl_monitors"], _ = run(
        f"runuser -u hanzo -- env XDG_RUNTIME_DIR=/run/user/{hanzo_uid} WAYLAND_DISPLAY={wayland_disp} HYPRLAND_INSTANCE_SIGNATURE=$(ls /run/user/{hanzo_uid}/hypr 2>/dev/null | head -n1) hyprctl monitors 2>&1 || true",
        timeout=10,
    )

result = {
    "uname": uname,
    "hyprland_running": hypr_ok,
    "quickshell_running": qs_ok,
    "diag_info": diag_info,
    "hanzod_service": hanzod_state,
    "hanzod_version": hanzod_ver,
    "hanzo_appd_service": appd_state,
    "hanzod_health_rc": hanzod_rc,
    "ai_status": ai_status,
    "no_engine_chat_rc": chat_no_engine_rc,
    "no_engine_chat_body": json.loads(chat_no_engine_raw),
    "bundle_install_rc": inst_rc,
    "entitlement_chat": json.loads(ent_chat_raw),
    "entitlement_agents": json.loads(ent_agents_raw),
    "local_chat_app_rc": app_html_rc,
    "local_chat_app_title": ("HANZO CHAT" in app_html),
    "open_chat_rc": open_chat_rc,
    "open_chat_url": open_chat_out,
    "open_agents_rc": open_agents_rc,
    "desktop_count": int(desktop_count_s),
    "screenshot_ok": bool(shot_b64),
    "screenshot_b64_len": len(shot_b64),
}
print("=== HANZO_VM_JSON_START ===")
print(json.dumps(result))
print("=== HANZO_VM_JSON_END ===")
if shot_b64:
    print("=== HANZO_SCREENSHOT_START ===")
    print(shot_b64)
    print("=== HANZO_SCREENSHOT_END ===")
EOF
python3 /tmp/hanzo-guest-verify.py
echo "GUEST_VERIFY_EXIT=$?"
poweroff
'''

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
                os.write(master, guest_script.encode("utf-8"))
                commands_sent = True
            if "GUEST_VERIFY_EXIT=" in text and not verify_done:
                verify_done = True
        if proc.poll() is not None:
            break
    # Wait cleanly for QEMU process exit after poweroff
    if proc.poll() is None:
        try:
            proc.wait(timeout=30)
        except subprocess.TimeoutExpired:
            print("ERROR: QEMU did not exit cleanly after poweroff!", file=sys.stderr)
            proc.kill()
            sys.exit(1)
finally:
    os.close(master)
    log_f.close()

if proc.returncode != 0:
    print(f"ERROR: QEMU exited with non-zero code {proc.returncode}", file=sys.stderr)
    sys.exit(1)

transcript = open(log_path, "r", errors="replace").read()
m_json = re.search(r"^=== HANZO_VM_JSON_START ===[\r\n]+(\{.*?\})[\r\n]+=== HANZO_VM_JSON_END ===", transcript, re.S | re.M)
if not m_json:
    print("ERROR: Structured VM JSON result not found in transcript!", file=sys.stderr)
    print(transcript[-3000:], file=sys.stderr)
    sys.exit(1)

res = json.loads(m_json.group(1))
with open(json_path, "w", encoding="utf-8") as f:
    json.dump(res, f, indent=2)

m_shot = re.search(r"^=== HANZO_SCREENSHOT_START ===[\r\n]+([A-Za-z0-9+/=\r\n]+?)[\r\n]+=== HANZO_SCREENSHOT_END ===", transcript, re.S | re.M)
if m_shot:
    raw_b64 = re.sub(r"\s+", "", m_shot.group(1))
    with open(png_path, "wb") as f:
        f.write(base64.b64decode(raw_b64))

assert res["hyprland_running"] is True, res
assert res["quickshell_running"] is True, res
assert res["hanzod_service"] == "active", res
assert res["hanzo_appd_service"] == "active", res
assert res["hanzod_health_rc"] == 200, res
assert res["ai_status"]["inference_ready"] is False, res
assert res["no_engine_chat_rc"] == 503, res
assert res["no_engine_chat_body"]["error"]["code"] == "local_inference_unavailable", res
assert res["bundle_install_rc"] == 200, res
assert res["entitlement_chat"]["allowed"] is True and res["entitlement_chat"]["local_installed"] is True, res
assert res["entitlement_agents"]["allowed"] is False, res
assert res["local_chat_app_rc"] == 200 and res["local_chat_app_title"] is True, res
assert res["open_chat_rc"] == 0 and res["open_chat_url"] == "http://127.0.0.1:3695/apps/chat/", res
assert res["open_agents_rc"] == 3, res
assert res["desktop_count"] == 99, res
assert res["screenshot_ok"] is True, res

print(f"    [VM PASS] Graphical Hyprland + Quickshell, native hanzod ({res['hanzod_version']}), local bundle serving, fail-closed 503, screenshot saved to {png_path}, clean QEMU exit=0")
PY
  ok "QEMU ${HOST_ARCH} graphical Hanzo OS VM passed all checks and exited cleanly"
fi

printf '\nAll %d verification checks passed.\n' "$PASS"
