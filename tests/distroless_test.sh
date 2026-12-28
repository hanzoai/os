#!/usr/bin/env bash
# End-to-end verification of the Hanzo OS Distroless OCI image family
# (oci.hanzo.ai/hanzoai/os:{static,cc,base}).
#
# Usage:
#   bash tests/distroless_test.sh                # verify host arch (if Nix present) or static checks
#   bash tests/distroless_test.sh x86_64-linux   # verify a specific Nix system
#   bash tests/distroless_test.sh --all          # verify both x86_64-linux and aarch64-linux
set -euo pipefail

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(CDPATH= cd -- "$script_dir/.." && pwd)
export PATH="/nix/var/nix/profiles/default/bin:${HOME}/.nix-profile/bin:${PATH}"

echo "== hanzoai/os distroless verification =="

# 1. Always verify declarative invariants in distroless/default.nix and flake.nix.
python3 - "$root" <<'PY'
import pathlib, sys

root = pathlib.Path(sys.argv[1])
dist = (root / "distroless/default.nix").read_text()
flake = (root / "flake.nix").read_text()

for needle in [
    'created = "1970-01-01T00:00:01Z"',
    'nonrootUid = "65532"',
    'nonrootGid = "65532"',
    'ca-certificates.crt',
    'ca-bundle.crt',
    'usr/share/zoneinfo',
    'etc/nsswitch.conf',
    'chmod 1777 tmp',
    'versionAtLeast pkgs.openssl.version "3.5.0"',
    'distroless-static',
    'distroless-cc',
    'distroless-base',
    'oci.hanzo.ai/hanzoai/os',
]:
    assert needle in dist, f"missing {needle!r} in distroless/default.nix"

for forbidden in ["gcr.io/distroless", "debian", "apt-get", "ghcr.io"]:
    assert forbidden not in dist.lower(), f"forbidden reference {forbidden!r} in distroless/default.nix"

assert "import ./distroless" in flake, "flake.nix must wire ./distroless"
print("ok: static invariants in distroless/default.nix and flake.nix passed")
PY

if ! command -v nix >/dev/null 2>&1 || ! nix --extra-experimental-features "nix-command flakes" store info >/dev/null 2>&1; then
  echo "note: nix daemon unavailable on this host; static checks passed (run on a Nix Linux host for full image verification)"
  exit 0
fi

# Determine target systems.
systems=()
if [ "${1:-}" = "--all" ]; then
  systems=("x86_64-linux" "aarch64-linux")
elif [ -n "${1:-}" ]; then
  systems=("$1")
else
  case "$(uname -m)" in
    x86_64)        systems=("x86_64-linux") ;;
    aarch64|arm64) systems=("aarch64-linux") ;;
    *) echo "unsupported arch: $(uname -m)" >&2; exit 1 ;;
  esac
fi

verify_system() {
  local sys="$1"
  local expected_arch="amd64"
  local expected_loader="lib64/ld-linux-x86-64.so.2"
  if [ "$sys" = "aarch64-linux" ]; then
    expected_arch="arm64"
    expected_loader="lib/ld-linux-aarch64.so.1"
  fi

  echo ""
  echo "--- Building & verifying distroless images for ${sys} ---"

  local static_tar cc_tar base_tar
  static_tar=$(nix build --no-link --print-out-paths "${root}#packages.${sys}.distroless-static")
  cc_tar=$(nix build --no-link --print-out-paths "${root}#packages.${sys}.distroless-cc")
  base_tar=$(nix build --no-link --print-out-paths "${root}#packages.${sys}.distroless-base")

  echo "  static: ${static_tar}"
  echo "  cc:     ${cc_tar}"
  echo "  base:   ${base_tar}"

  python3 - "$sys" "$expected_arch" "$expected_loader" "$static_tar" "$cc_tar" "$base_tar" <<'PY'
import io, json, os, pathlib, posixpath, re, subprocess, sys, tarfile

nix_sys, exp_arch, exp_loader, static_tar, cc_tar, base_tar = sys.argv[1:7]

class VirtualImage:
    """In-memory view of an OCI/Docker image tarball's merged layers."""
    def __init__(self, variant: str, tar_path: str):
        self.variant = variant
        self.entries = {}  # norm_path -> dict(kind, mode, uid, gid, linkname, size, data)
        with tarfile.open(tar_path, "r:*") as tf:
            manifest = json.loads(tf.extractfile("manifest.json").read().decode())[0]
            self.cfg = json.loads(tf.extractfile(manifest["Config"]).read().decode())
            for layer_rel in manifest["Layers"]:
                layer_bytes = tf.extractfile(layer_rel).read()
                with tarfile.open(fileobj=io.BytesIO(layer_bytes), mode="r:*") as ltf:
                    for m in ltf.getmembers():
                        norm = posixpath.normpath(m.name).lstrip("/")
                        if norm in ("", "."):
                            continue
                        if m.isdir():
                            kind = "dir"
                            data = None
                        elif m.issym():
                            kind = "sym"
                            data = None
                        elif m.islnk():
                            kind = "lnk"
                            data = None
                        elif m.isfile():
                            kind = "file"
                            # Keep contents for small config/text files (<2 MiB)
                            if m.size <= 2 * 1024 * 1024:
                                f = ltf.extractfile(m)
                                data = f.read() if f else b""
                            else:
                                data = None
                        else:
                            kind = "other"
                            data = None
                        self.entries[norm] = {
                            "kind": kind,
                            "mode": m.mode & 0o7777,
                            "uid": m.uid,
                            "gid": m.gid,
                            "linkname": m.linkname,
                            "size": m.size,
                            "data": data,
                        }

    def resolve(self, rel: str):
        """Resolve symlinks (including intermediate directory symlinks) inside the image."""
        parts = [p for p in rel.lstrip("/").split("/") if p and p != "."]
        cur = ""
        hops = 0
        i = 0
        while i < len(parts):
            cur = f"{cur}/{parts[i]}" if cur else parts[i]
            e = self.entries.get(cur)
            if e and e["kind"] == "sym":
                hops += 1
                assert hops <= 40, f"{self.variant}: symlink loop resolving /{rel}"
                target = e["linkname"]
                rest = parts[i + 1:]
                if target.startswith("/"):
                    parts = [p for p in target.lstrip("/").split("/") if p and p != "."] + rest
                else:
                    parent = posixpath.dirname(cur)
                    joined = posixpath.normpath(posixpath.join(parent, target)).lstrip("/")
                    parts = [p for p in joined.split("/") if p and p != "."] + rest
                cur = ""
                i = 0
                continue
            i += 1
        return cur, self.entries.get(cur)

    def read_text(self, rel: str) -> str:
        resolved, e = self.resolve(rel)
        assert e is not None and e["kind"] == "file", f"{self.variant}: /{rel} -> /{resolved} is not a file"
        assert e["data"] is not None, f"{self.variant}: /{rel} too large for inline read"
        return e["data"].decode("utf-8", errors="replace")

def verify_common(img: VirtualImage):
    v = img.variant
    cfg = img.cfg
    assert cfg["created"] in ("1970-01-01T00:00:01Z", "1970-01-01T00:00:01+00:00"), \
        f"{v}: bad created={cfg['created']}"
    assert cfg["os"] == "linux", f"{v}: bad os={cfg['os']}"
    assert cfg["architecture"] == exp_arch, f"{v}: bad arch={cfg['architecture']} != {exp_arch}"
    assert cfg["config"]["User"] == "65532:65532", f"{v}: bad User={cfg['config'].get('User')}"
    env = cfg["config"].get("Env", [])
    assert "SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt" in env, f"{v}: missing SSL_CERT_FILE"

    # /tmp 1777 and /home/nonroot owned by 65532:65532
    tmp_e = img.entries.get("tmp")
    assert tmp_e and tmp_e["kind"] == "dir" and tmp_e["mode"] == 0o1777, \
        f"{v}: /tmp expected dir mode 01777, got {tmp_e}"
    home_e = img.entries.get("home/nonroot")
    assert home_e and home_e["kind"] == "dir" and home_e["uid"] == 65532 and home_e["gid"] == 65532, \
        f"{v}: /home/nonroot expected 65532:65532, got {home_e}"

    # CA bundles
    for cert_rel in ("etc/ssl/certs/ca-bundle.crt", "etc/ssl/certs/ca-certificates.crt"):
        text = img.read_text(cert_rel)
        assert "BEGIN CERTIFICATE" in text, f"{v}: /{cert_rel} is not a PEM CA bundle"

    # tzdata
    utc_path, utc_e = img.resolve("usr/share/zoneinfo/UTC")
    assert utc_e and utc_e["kind"] == "file" and utc_e["size"] > 0, \
        f"{v}: /usr/share/zoneinfo/UTC -> /{utc_path} missing"

    # passwd, group, nsswitch, os-release
    passwd = img.read_text("etc/passwd")
    for entry in ("root:x:0:0:", "nonroot:x:65532:65532:", "nobody:x:65534:65534:"):
        assert entry in passwd, f"{v}: missing {entry} in /etc/passwd"

    group = img.read_text("etc/group")
    for entry in ("root:x:0:", "nonroot:x:65532:", "nobody:x:65534:"):
        assert entry in group, f"{v}: missing {entry} in /etc/group"

    nsswitch = img.read_text("etc/nsswitch.conf")
    assert "hosts: files dns" in nsswitch, f"{v}: missing hosts in /etc/nsswitch.conf"

    os_rel = img.read_text("etc/os-release")
    assert "ID=hanzo" in os_rel and "debian" not in os_rel.lower(), f"{v}: bad /etc/os-release"

def verify_no_shell(img: VirtualImage):
    v = img.variant
    forbidden = [
        "bin/sh", "usr/bin/sh", "bin/bash", "usr/bin/bash",
        "bin/ash", "bin/dash", "bin/busybox", "usr/bin/apt",
        "usr/bin/apt-get", "usr/bin/dpkg",
    ]
    for rel in forbidden:
        assert rel not in img.entries, f"{v}: forbidden path exists: /{rel}"
    for path in img.entries:
        if path.startswith("nix/store/"):
            top = path.split("/", 3)[2].lower()
            for bad in ("-bash-", "-busybox-", "-dash-", "-zsh-", "-coreutils-"):
                assert bad not in top, f"{v}: forbidden store path in image: {top}"

# 1. Verify static
img_static = VirtualImage("static", static_tar)
verify_common(img_static)
verify_no_shell(img_static)
for path in img_static.entries:
    assert "libc.so" not in posixpath.basename(path), f"static: unexpected libc found: /{path}"
print(f"  ok [{nix_sys}]: static (zero shell, zero libc, cacert, tzdata, nonroot 65532, /tmp 1777)")

# 2. Verify cc
img_cc = VirtualImage("cc", cc_tar)
verify_common(img_cc)
verify_no_shell(img_cc)
loader_resolved, loader_e = img_cc.resolve(exp_loader)
assert loader_e and loader_e["kind"] == "file", f"cc: dynamic loader /{exp_loader} missing"
for libname in ("libc.so.6", "libgcc_s.so.1", "libstdc++.so.6", "libz.so.1", "libssl.so.3", "libcrypto.so.3"):
    lr, le = img_cc.resolve(f"lib/{libname}")
    assert le and le["kind"] == "file", f"cc: /lib/{libname} -> /{lr} missing"
openssl_cnf_r, openssl_cnf_e = img_cc.resolve("etc/ssl/openssl.cnf")
assert openssl_cnf_e and openssl_cnf_e["kind"] == "file", "cc: /etc/ssl/openssl.cnf missing"
print(f"  ok [{nix_sys}]: cc (zero shell, FHS loader /{exp_loader}, glibc, libgcc_s, libstdc++, zlib, OpenSSL libs)")

# 3. Verify base
img_base = VirtualImage("base", base_tar)
verify_common(img_base)
assert img_base.cfg["config"].get("Entrypoint") == ["/bin/tini", "--"], "base: bad Entrypoint"
for binname in ("bin/tini", "bin/sh", "bin/busybox", "bin/curl", "bin/openssl", "usr/bin/env"):
    br, be = img_base.resolve(binname)
    assert be and be["kind"] == "file", f"base: /{binname} -> /{br} missing"
# Confirm bash was NOT pulled into base via wcurl
for path in img_base.entries:
    if path.startswith("nix/store/"):
        top = path.split("/", 3)[2].lower()
        assert "-bash-" not in top, f"base: unexpected bash store path: {top}"

# 4. Live runtime verification of cc's exact OpenSSL library (libcrypto.so.3 & libssl.so.3)
#    plus base's curl, openssl, busybox /bin/sh, and tini.
cc_libcrypto_store = "/" + img_cc.resolve("lib/libcrypto.so.3")[0]
cc_openssl_libdir = posixpath.dirname(cc_libcrypto_store)
base_openssl_store = "/" + img_base.resolve("bin/openssl")[0]
base_curl_store = "/" + img_base.resolve("bin/curl")[0]
base_sh_store = "/" + img_base.resolve("bin/sh")[0]
base_tini_store = "/" + img_base.resolve("bin/tini")[0]

env_cc = os.environ.copy()
env_cc["LD_LIBRARY_PATH"] = cc_openssl_libdir

ver_out = subprocess.check_output([base_openssl_store, "version", "-a"], env=env_cc, text=True)
m = re.search(r"OpenSSL\s+(\d+)\.(\d+)\.(\d+)", ver_out)
assert m, f"failed to parse OpenSSL version from: {ver_out}"
major, minor, patch = int(m.group(1)), int(m.group(2)), int(m.group(3))
assert (major, minor) >= (3, 5), f"OpenSSL {major}.{minor}.{patch} < 3.5.0"

kem_out = subprocess.check_output([base_openssl_store, "list", "-kem-algorithms"], env=env_cc, text=True)
for alg in ("ML-KEM-512", "ML-KEM-768", "ML-KEM-1024"):
    assert alg in kem_out, f"cc OpenSSL missing PQ KEM {alg}"

sig_out = subprocess.check_output([base_openssl_store, "list", "-signature-algorithms"], env=env_cc, text=True)
for alg in ("ML-DSA-44", "ML-DSA-65", "ML-DSA-87"):
    assert alg in sig_out, f"cc OpenSSL missing PQ signature {alg}"

groups_out = subprocess.check_output([base_openssl_store, "list", "-tls-groups"], env=env_cc, text=True)
assert "MLKEM1024" in groups_out, "cc OpenSSL missing Pure-PQ TLS group MLKEM1024"

curl_ver = subprocess.check_output([base_curl_store, "-V"], text=True)
cm = re.search(r"OpenSSL/(\d+)\.(\d+)\.(\d+)", curl_ver)
assert cm and (int(cm.group(1)), int(cm.group(2))) >= (3, 5), \
    f"base curl not linked against OpenSSL >= 3.5: {curl_ver}"

sh_out = subprocess.check_output([base_sh_store, "sh", "-c", "echo hanzo-base-ok"], text=True).strip()
assert sh_out == "hanzo-base-ok", f"base /bin/sh failed: {sh_out}"

tini_ver = subprocess.check_output([base_tini_store, "--version"], text=True).strip()
assert "tini" in tini_ver.lower(), f"base tini failed: {tini_ver}"

print(f"  ok [{nix_sys}]: OpenSSL {major}.{minor}.{patch} Pure-PQ verified in cc ({cc_libcrypto_store}): ML-KEM-512/768/1024, MLKEM1024, ML-DSA-44/65/87")
print(f"  ok [{nix_sys}]: base verified ({tini_ver}, busybox /bin/sh, {curl_ver.splitlines()[0]})")
PY
}

for s in "${systems[@]}"; do
  verify_system "$s"
done

echo ""
echo "PASS: all Hanzo OS Distroless verification checks passed"
