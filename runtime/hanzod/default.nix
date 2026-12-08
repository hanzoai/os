# runtime/hanzod — Single local Hanzo intelligence + .zip app server + MCP/ZAP + entitlement cache.
# Execs the native hanzod binary when installed on the host, or starts the built-in stdlib
# hanzod-bridge daemon on 127.0.0.1:3690 so fresh NixOS/VM boots expose healthy status & fail-closed
# entitlement checks immediately (zero Electron, zero Node daemon).
# License: MIT OR Apache-2.0
{ pkgs, appsRegistryJson ? null }:

let
  catalogFallback =
    if appsRegistryJson != null
    then "${appsRegistryJson}"
    else "/etc/hanzo/apps-registry.json";

  hanzodBridgePy = pkgs.writeText "hanzod-bridge.py" ''
    #!/usr/bin/env python3
    """Minimal built-in hanzod HTTP runtime bridge (stdlib only).

    Endpoints:
      GET  /healthz
      GET  /v1/ai/status
      GET  /v1/entitlements/check?app=<id>
      GET  /v1/apps
      POST /v1/chat/completions
    """
    import http.server
    import json
    import os
    import pathlib
    import socketserver
    import urllib.parse
    import urllib.request

    HOST = os.environ.get("HANZOD_HOST", "127.0.0.1")
    PORT = int(os.environ.get("HANZOD_PORT", "3690"))
    CATALOG_PATH = os.environ.get("HANZO_APPS_REGISTRY", "${catalogFallback}")
    APPS_DIR = pathlib.Path(os.environ.get("HANZO_APPS_DIR", os.path.join(os.environ.get("HOME", "/tmp"), ".local/share/hanzo/apps")))
    ENGINE_URL = os.environ.get("HANZO_ENGINE_URL", "")
    ACTIVE_MODEL = os.environ.get("HANZO_ACTIVE_MODEL", "zen-local-standby")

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

    CATALOG = load_catalog()

    class HanzodHandler(http.server.BaseHTTPRequestHandler):
        server_version = "hanzod/1.0"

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
                self._send_json(200, {"status": "ok", "service": "hanzod"})
                return

            if parsed.path == "/v1/ai/status":
                self._send_json(200, {
                    "status": "ok",
                    "healthy": True,
                    "service": "hanzod",
                    "mode": "bridge" if not ENGINE_URL else "engine-proxy",
                    "active_model": ACTIVE_MODEL,
                    "active_agents": 0,
                    "agents": [],
                    "entitlement_tier": "free",
                    "catalog_count": len(CATALOG),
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
                local_zip = (APPS_DIR / f"{app_id}.zip").is_file() or (APPS_DIR / app_id).is_dir()
                # Strict fail-closed entitlement policy: free tier is allowed locally;
                # founders/paid tiers MUST be authorized via IAM + Entitlement service.
                allowed = (tier == "free")
                self._send_json(200, {
                    "app": app_id,
                    "tier": tier,
                    "allowed": allowed,
                    "local_installed": local_zip,
                    "entitlement_owner": "iam+entitlement-service+hanzod+cloud-ingress",
                    "reason": "free_tier" if allowed else "requires_iam_entitlement",
                })
                return

            if parsed.path == "/v1/apps":
                installed = []
                if APPS_DIR.is_dir():
                    for p in sorted(APPS_DIR.iterdir()):
                        installed.append(p.stem if p.suffix == ".zip" else p.name)
                self._send_json(200, {
                    "catalog_count": len(CATALOG),
                    "local_installed": installed,
                })
                return

            self._send_json(404, {"error": "not_found", "path": parsed.path})

        def do_POST(self):
            parsed = urllib.parse.urlparse(self.path)
            if parsed.path == "/v1/chat/completions":
                length = int(self.headers.get("Content-Length", "0"))
                raw = self.rfile.read(length) if length > 0 else b"{}"
                if ENGINE_URL:
                    try:
                        req = urllib.request.Request(
                            ENGINE_URL.rstrip("/") + "/v1/chat/completions",
                            data=raw,
                            headers={"Content-Type": "application/json"},
                            method="POST",
                        )
                        with urllib.request.urlopen(req, timeout=25) as resp:
                            body = resp.read()
                            self.send_response(resp.status)
                            self.send_header("Content-Type", "application/json")
                            self.send_header("Content-Length", str(len(body)))
                            self.end_headers()
                            self.wfile.write(body)
                            return
                    except Exception as exc:
                        self._send_json(502, {"error": f"engine proxy failed: {exc}"})
                        return
                self._send_json(200, {
                    "id": "hanzod-local",
                    "object": "chat.completion",
                    "model": ACTIVE_MODEL,
                    "choices": [{
                        "index": 0,
                        "message": {
                            "role": "assistant",
                            "content": "hanzod is online (standby bridge). Set HANZO_ENGINE_URL or install native hanzod for local model inference.",
                        },
                        "finish_reason": "stop",
                    }],
                })
                return

            self._send_json(404, {"error": "not_found", "path": parsed.path})

    class ReuseTCPServer(socketserver.ThreadingTCPServer):
        allow_reuse_address = True

    if __name__ == "__main__":
        with ReuseTCPServer((HOST, PORT), HanzodHandler) as httpd:
            httpd.serve_forever()
  '';

  hanzod = pkgs.writeShellApplication {
    name = "hanzod";
    runtimeInputs = [ pkgs.python3 pkgs.coreutils ];
    text = ''
      set -euo pipefail

      if [[ -n "''${HANZOD_NATIVE_BIN:-}" && -x "''${HANZOD_NATIVE_BIN}" ]]; then
        exec "''${HANZOD_NATIVE_BIN}" "$@"
      fi

      for candidate in "/usr/local/bin/hanzod" "''${HOME:-/nonexistent}/.local/bin/hanzod"; do
        if [[ -x "$candidate" && "$(readlink -f "$candidate")" != "$(readlink -f "$0")" ]]; then
          exec "$candidate" "$@"
        fi
      done

      exec python3 "${hanzodBridgePy}"
    '';
  };
in
{
  inherit hanzod hanzodBridgePy;
}
