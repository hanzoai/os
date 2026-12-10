# runtime/hanzod — Native Hanzo OS daemon (hanzoai/node hanzod) + local app/AI gateway (hanzo-appd).
# Native hanzod runs the Rust binary from github.com/hanzoai/node on 127.0.0.1:3690.
# hanzo-appd serves verified local app bundles (/apps/<id>/), cached IAM entitlements,
# and local-only OpenAI-compatible inference proxying (/v1/ai/status, /v1/models, /v1/chat/completions)
# on 127.0.0.1:3691 with strict fail-closed 503 when no local engine is running.
# License: MIT OR Apache-2.0
{ pkgs, appsRegistryJson ? null }:

let
  inherit (pkgs) lib;

  version = "1.19.6";

  hanzodSources = {
    x86_64-linux = {
      url = "https://github.com/hanzoai/node/releases/download/v${version}/hanzod-linux-amd64.tar.gz";
      sha256 = "09da137a9819a2d674fd4546c912832fd97f601b7d6ab1a8dc2316d26468412f";
    };
    aarch64-linux = {
      url = "https://github.com/hanzoai/node/releases/download/v${version}/hanzod-linux-arm64.tar.gz";
      sha256 = "243ee167d3df500fda3f27a3a4712639d8e27825557d6d7726b635bc4f40a5ae";
    };
    x86_64-darwin = {
      url = "https://github.com/hanzoai/node/releases/download/v${version}/hanzod-darwin-amd64.tar.gz";
      sha256 = "662e94226f3c1fdff57c6d9256da2c11a13da0852d20c403fbc8a339dbe62282";
    };
    aarch64-darwin = {
      url = "https://github.com/hanzoai/node/releases/download/v${version}/hanzod-darwin-arm64.tar.gz";
      sha256 = "0408ca06beed10870357695038c9b069ae8a3910fde2dce5fb2cc006f29e8c17";
    };
  };

  srcInfo = hanzodSources.${pkgs.stdenv.hostPlatform.system}
    or (throw "Unsupported system for native hanzod: ${pkgs.stdenv.hostPlatform.system}");

  hanzod = pkgs.stdenv.mkDerivation {
    pname = "hanzod";
    inherit version;

    src = pkgs.fetchurl {
      inherit (srcInfo) url sha256;
    };

    sourceRoot = ".";

    nativeBuildInputs = lib.optionals pkgs.stdenv.isLinux [ pkgs.autoPatchelfHook ];
    buildInputs = lib.optionals pkgs.stdenv.isLinux [ pkgs.stdenv.cc.cc.lib ];

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/bin"
      install -m 0755 hanzod "$out/bin/hanzod"
      runHook postInstall
    '';

    meta = with lib; {
      description = "Native Hanzo OS unified daemon (hanzoai/node)";
      homepage = "https://github.com/hanzoai/node";
      license = licenses.bsd3;
      mainProgram = "hanzod";
    };
  };

  catalogFallback =
    if appsRegistryJson != null
    then "${appsRegistryJson}"
    else "/etc/hanzo/apps-registry.json";

  # Local application bundle server, cached IAM entitlement verifier, and local inference proxy.
  hanzoAppdPy = pkgs.writeText "hanzo-appd.py" ''
    #!/usr/bin/env python3
    """Hanzo OS local application bundle & AI gateway (hanzo-appd).

    Endpoints:
      GET  /healthz
      GET  /v1/ai/status
      GET  /v1/models
      POST /v1/chat/completions   (streaming SSE + non-streaming, fail-closed 503 if no engine)
      GET  /v1/entitlements/check?app=<id>
      GET  /v1/apps
      POST /v1/apps/install
      GET  /apps/<id>/...         (verified local bundle static serving)
    """
    import hashlib
    import http.server
    import json
    import mimetypes
    import os
    import pathlib
    import shutil
    import socketserver
    import urllib.error
    import urllib.parse
    import urllib.request
    import zipfile

    HOST = os.environ.get("HANZO_APPD_HOST", "127.0.0.1")
    PORT = int(os.environ.get("HANZO_APPD_PORT", "3695"))
    HANZOD_URL = os.environ.get("HANZOD_URL", "http://127.0.0.1:3690").rstrip("/")
    ENGINE_URL = os.environ.get("HANZO_ENGINE_URL", "").rstrip("/")
    PRIVATE_MODE = os.environ.get("HANZO_PRIVATE_MODE", "1") == "1"
    CATALOG_PATH = os.environ.get("HANZO_APPS_REGISTRY", "${catalogFallback}")
    APPS_DIR = pathlib.Path(os.environ.get(
        "HANZO_APPS_DIR",
        os.path.join(os.environ.get("HOME", "/var/lib/hanzo"), ".local/share/hanzo/apps"),
    ))
    BUNDLES_DIR = pathlib.Path(os.environ.get("HANZO_APP_BUNDLES_DIR", "/etc/hanzo/app-bundles"))
    ENTITLEMENTS_FILE = pathlib.Path(os.environ.get(
        "HANZO_ENTITLEMENTS_FILE",
        os.path.join(os.environ.get("HOME", "/var/lib/hanzo"), ".local/share/hanzo/entitlements.json"),
    ))

    def load_catalog():
        candidates = [CATALOG_PATH]
        home = os.environ.get("HOME")
        if home:
            candidates.insert(0, os.path.join(home, ".config/hanzo/apps-registry.json"))
        for candidate in candidates:
            p = pathlib.Path(candidate)
            if p.is_file():
                try:
                    data = json.loads(p.read_text(encoding="utf-8"))
                    return {a["id"]: a for a in data.get("apps", []) if "id" in a}
                except Exception:
                    pass
        return {}

    def load_cached_grants():
        if ENTITLEMENTS_FILE.is_file():
            try:
                data = json.loads(ENTITLEMENTS_FILE.read_text(encoding="utf-8"))
                return data.get("grants", {})
            except Exception:
                return {}
        return {}

    def sha256_file(path: pathlib.Path) -> str:
        h = hashlib.sha256()
        with path.open("rb") as f:
            for chunk in iter(lambda: f.read(65536), b""):
                h.update(chunk)
        return h.hexdigest()

    def bundle_info(app_id: str):
        app_dir = APPS_DIR / app_id
        manifest_path = app_dir / "manifest.json"
        if app_dir.is_dir() and manifest_path.is_file():
            try:
                manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
                entry = manifest.get("entry", "index.html")
                entry_path = (app_dir / entry).resolve()
                if not entry_path.is_relative_to(app_dir.resolve()) or not entry_path.is_file():
                    return None
                expected_sha = manifest.get("entry_sha256")
                actual_sha = sha256_file(entry_path)
                if expected_sha and actual_sha != expected_sha:
                    return None
                return {
                    "installed": True,
                    "path": str(app_dir),
                    "entry": entry,
                    "entry_sha256": actual_sha,
                    "manifest": manifest,
                }
            except Exception:
                return None
        return None

    def probe_hanzod():
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        try:
            with opener.open(HANZOD_URL + "/healthz", timeout=1.5) as resp:
                return resp.status == 200
        except Exception:
            return False

    def probe_engine_models():
        if not ENGINE_URL:
            return False, []
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        try:
            with opener.open(ENGINE_URL + "/v1/models", timeout=2.5) as resp:
                if resp.status != 200:
                    return False, []
                data = json.loads(resp.read().decode("utf-8"))
                models = [m.get("id") for m in data.get("data", []) if m.get("id")]
                return True, models
        except Exception:
            return False, []

    CATALOG = load_catalog()

    class HanzoAppdHandler(http.server.BaseHTTPRequestHandler):
        server_version = "hanzo-appd/1.0"

        def log_message(self, fmt, *args):
            pass

        def _send_json(self, code, payload):
            body = (json.dumps(payload) + "\n").encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            parsed = urllib.parse.urlparse(self.path)
            if parsed.path in ("/healthz", "/v1/health"):
                self._send_json(200, {
                    "status": "ok",
                    "service": "hanzo-appd",
                    "hanzod_online": probe_hanzod(),
                })
                return

            if parsed.path == "/v1/ai/status":
                hanzod_ok = probe_hanzod()
                engine_ok, models = probe_engine_models()
                active_model = models[0] if models else None
                self._send_json(200, {
                    "status": "ok" if hanzod_ok else "degraded",
                    "healthy": hanzod_ok,
                    "service": "hanzod+hanzo-appd",
                    "mode": "local-engine" if engine_ok else "no-engine",
                    "hanzod_online": hanzod_ok,
                    "inference_configured": bool(ENGINE_URL),
                    "inference_ready": engine_ok and bool(models),
                    "active_model": active_model,
                    "models": models,
                    "private_mode": PRIVATE_MODE,
                    "cloud_fallback": False,
                    "active_agents": 0,
                    "agents": [],
                    "entitlement_tier": "free",
                    "catalog_count": len(CATALOG),
                })
                return

            if parsed.path == "/v1/models":
                engine_ok, models = probe_engine_models()
                if not engine_ok or not models:
                    self._send_json(503, {
                        "error": {
                            "code": "local_inference_unavailable",
                            "message": "No local inference engine/model is currently loaded.",
                        }
                    })
                    return
                self._send_json(200, {
                    "object": "list",
                    "data": [{"id": m, "object": "model", "owned_by": "local"} for m in models],
                })
                return

            if parsed.path == "/v1/entitlements/check":
                qs = urllib.parse.parse_qs(parsed.query)
                app_id = (qs.get("app") or [""])[0]
                app = CATALOG.get(app_id)
                if not app:
                    self._send_json(404, {"allowed": False, "error": "unknown_app", "app": app_id})
                    return
                tier = app.get("tier", "founders")
                binfo = bundle_info(app_id)
                grants = load_cached_grants()
                grant = grants.get(app_id) or grants.get("founders")
                has_grant = bool(grant and grant.get("active") is True)
                allowed = (tier == "free") or has_grant
                self._send_json(200, {
                    "app": app_id,
                    "tier": tier,
                    "allowed": allowed,
                    "local_installed": binfo is not None,
                    "bundle_sha256": binfo["entry_sha256"] if binfo else None,
                    "private_mode": PRIVATE_MODE,
                    "entitlement_owner": "iam+entitlement-service+hanzod+cloud-ingress",
                    "reason": "free_tier" if tier == "free" else ("cached_iam_grant" if has_grant else "requires_iam_entitlement"),
                })
                return

            if parsed.path == "/v1/apps":
                installed = []
                if APPS_DIR.is_dir():
                    for p in sorted(APPS_DIR.iterdir()):
                        if p.is_dir() and bundle_info(p.name) is not None:
                            installed.append(p.name)
                self._send_json(200, {
                    "catalog_count": len(CATALOG),
                    "local_installed": installed,
                    "apps_dir": str(APPS_DIR),
                })
                return

            if parsed.path.startswith("/apps/"):
                parts = parsed.path[len("/apps/"):].split("/", 1)
                app_id = parts[0]
                rel = parts[1] if len(parts) > 1 and parts[1] else "index.html"
                app = CATALOG.get(app_id)
                if not app:
                    self._send_json(404, {"error": "unknown_app", "app": app_id})
                    return
                binfo = bundle_info(app_id)
                if not binfo:
                    self._send_json(404, {"error": "app_not_installed_locally", "app": app_id})
                    return
                tier = app.get("tier", "founders")
                grants = load_cached_grants()
                grant = grants.get(app_id) or grants.get("founders")
                if tier != "free" and not (grant and grant.get("active") is True):
                    self._send_json(403, {"error": "requires_iam_entitlement", "app": app_id, "tier": tier})
                    return
                app_root = pathlib.Path(binfo["path"]).resolve()
                target = (app_root / rel).resolve()
                if not target.is_relative_to(app_root) or not target.is_file():
                    self._send_json(404, {"error": "asset_not_found", "app": app_id, "path": rel})
                    return
                ctype, _ = mimetypes.guess_type(str(target))
                data = target.read_bytes()
                self.send_response(200)
                self.send_header("Content-Type", ctype or "application/octet-stream")
                self.send_header("Content-Length", str(len(data)))
                self.send_header("X-Content-Type-Options", "nosniff")
                self.send_header("Content-Security-Policy", "default-src 'self'; connect-src 'self' http://127.0.0.1:3690 http://127.0.0.1:3695; object-src 'none'")
                self.end_headers()
                self.wfile.write(data)
                return

            self._send_json(404, {"error": "not_found", "path": parsed.path})

        def do_POST(self):
            parsed = urllib.parse.urlparse(self.path)
            length = int(self.headers.get("Content-Length", "0"))
            raw = self.rfile.read(length) if length > 0 else b"{}"

            if parsed.path == "/v1/apps/install":
                try:
                    req = json.loads(raw.decode("utf-8"))
                except Exception:
                    self._send_json(400, {"error": "invalid_json"})
                    return
                app_id = req.get("app", "")
                if app_id not in CATALOG:
                    self._send_json(404, {"error": "unknown_app", "app": app_id})
                    return
                src_zip = BUNDLES_DIR / f"{app_id}.zip"
                src_dir = BUNDLES_DIR / app_id
                dest = APPS_DIR / app_id
                APPS_DIR.mkdir(parents=True, exist_ok=True)
                if src_zip.is_file():
                    if dest.exists():
                        shutil.rmtree(dest)
                    dest.mkdir(parents=True, exist_ok=True)
                    with zipfile.ZipFile(src_zip, "r") as zf:
                        for member in zf.namelist():
                            member_path = (dest / member).resolve()
                            if not member_path.is_relative_to(dest.resolve()):
                                self._send_json(400, {"error": "invalid_zip_path"})
                                return
                        zf.extractall(dest)
                elif src_dir.is_dir():
                    if dest.exists():
                        shutil.rmtree(dest)
                    shutil.copytree(src_dir, dest)
                else:
                    self._send_json(404, {"error": "bundle_source_not_found", "app": app_id})
                    return
                binfo = bundle_info(app_id)
                if not binfo:
                    self._send_json(422, {"error": "invalid_bundle_manifest_or_digest", "app": app_id})
                    return
                self._send_json(200, {"status": "installed", "app": app_id, "bundle": binfo})
                return

            if parsed.path == "/v1/chat/completions":
                engine_ok, models = probe_engine_models()
                if not engine_ok or not models:
                    self._send_json(503, {
                        "error": {
                            "code": "local_inference_unavailable",
                            "message": "No local inference engine is running. Start llama-server or configure HANZO_ENGINE_URL.",
                        }
                    })
                    return
                try:
                    payload = json.loads(raw.decode("utf-8"))
                except Exception:
                    self._send_json(400, {"error": {"code": "invalid_json", "message": "Invalid JSON body"}})
                    return

                req_model = payload.get("model")
                if req_model and req_model not in models:
                    self._send_json(404, {
                        "error": {
                            "code": "model_not_found",
                            "message": f"Requested local model '{req_model}' is not loaded. Available: {models}",
                        }
                    })
                    return

                stream = bool(payload.get("stream", False))
                opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
                req = urllib.request.Request(
                    ENGINE_URL + "/v1/chat/completions",
                    data=raw,
                    headers={"Content-Type": "application/json"},
                    method="POST",
                )
                try:
                    with opener.open(req, timeout=120) as resp:
                        if stream:
                            self.send_response(resp.status)
                            self.send_header("Content-Type", "text/event-stream")
                            self.send_header("Cache-Control", "no-cache")
                            self.end_headers()
                            while True:
                                chunk = resp.read(1024)
                                if not chunk:
                                    break
                                self.wfile.write(chunk)
                                self.wfile.flush()
                        else:
                            body = resp.read()
                            self.send_response(resp.status)
                            self.send_header("Content-Type", "application/json")
                            self.send_header("Content-Length", str(len(body)))
                            self.end_headers()
                            self.wfile.write(body)
                        return
                except urllib.error.HTTPError as exc:
                    err_body = exc.read()
                    self.send_response(exc.code)
                    self.send_header("Content-Type", "application/json")
                    self.send_header("Content-Length", str(len(err_body)))
                    self.end_headers()
                    self.wfile.write(err_body)
                    return
                except Exception as exc:
                    self._send_json(502, {"error": {"code": "engine_proxy_failed", "message": str(exc)}})
                    return

            self._send_json(404, {"error": "not_found", "path": parsed.path})

    class ReuseTCPServer(socketserver.ThreadingTCPServer):
        allow_reuse_address = True

    if __name__ == "__main__":
        with ReuseTCPServer((HOST, PORT), HanzoAppdHandler) as httpd:
            httpd.serve_forever()
  '';

  hanzoAppd = pkgs.writeShellApplication {
    name = "hanzo-appd";
    runtimeInputs = [ pkgs.python3 pkgs.coreutils ];
    text = ''
      set -euo pipefail
      exec python3 "${hanzoAppdPy}"
    '';
  };

  # Test-only standby bridge kept strictly for tests/verify-standby-inference.py (PR #12).
  hanzodStandbyBridge = pkgs.writeShellApplication {
    name = "hanzod-standby-bridge";
    runtimeInputs = [ pkgs.python3 pkgs.coreutils ];
    text = ''
      set -euo pipefail
      export HANZO_APPD_HOST="''${HANZOD_HOST:-127.0.0.1}"
      export HANZO_APPD_PORT="''${HANZOD_PORT:-3690}"
      exec python3 "${hanzoAppdPy}"
    '';
  };
in
{
  inherit hanzod hanzoAppd hanzodStandbyBridge;
}
