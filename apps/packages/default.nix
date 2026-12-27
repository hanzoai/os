# Unified Nix package set for Hanzo OS (desktop utilities, 99-app launchers, hanzod, compat, sandboxes).
# License: MIT OR Apache-2.0
{ pkgs }:

let
  registry = import ../registry { inherit pkgs; };
  bundles = import ../bundles { inherit pkgs; };
  runtime = import ../../runtime/hanzod {
    inherit pkgs;
    appsRegistryJson = registry.appsRegistryJson;
  };
  compat = import ../compatibility { inherit pkgs; };

  hanzoThemePkg = pkgs.runCommand "hanzo-theme" { } ''
    mkdir -p "$out/bin" "$out/share/hanzo/themes"
    cp -r ${../../desktop/themes/obsidian} "$out/share/hanzo/themes/obsidian"
    cp -r ${../../desktop/themes/vantablack} "$out/share/hanzo/themes/vantablack"
    cp -r ${../../desktop/themes/light} "$out/share/hanzo/themes/light"
    cat > "$out/bin/hanzo-theme" <<'EOF'
#!/usr/bin/env bash
export HANZO_THEMES_DIR="''${HANZO_THEMES_DIR:-@themesDir@}"
EOF
    tail -n +2 ${../../desktop/themes/hanzo-theme} >> "$out/bin/hanzo-theme"
    substituteInPlace "$out/bin/hanzo-theme" --replace "@themesDir@" "$out/share/hanzo/themes"
    chmod +x "$out/bin/hanzo-theme"
  '';

  hanzoSessionPkg = pkgs.runCommand "hanzo-session" {
    passthru.providedSessions = [ "hanzo-desktop" ];
  } ''
    mkdir -p "$out/bin" "$out/share/wayland-sessions"
    cp ${../../desktop/session/hanzo-session} "$out/bin/hanzo-session"
    chmod +x "$out/bin/hanzo-session"
    substitute ${../../desktop/session/hanzo-desktop.desktop} \
      "$out/share/wayland-sessions/hanzo-desktop.desktop" \
      --replace "Exec=hanzo-session" "Exec=$out/bin/hanzo-session" \
      --replace "TryExec=hanzo-session" "TryExec=$out/bin/hanzo-session"
  '';

  hanzoBuildPkg = pkgs.writeShellScriptBin "hanzo-build" (
    builtins.readFile ../../node/scripts/hanzo-build.sh
  );

  hanzoOsCli = pkgs.writeShellApplication {
    name = "hanzo-os";
    runtimeInputs = [ pkgs.curl pkgs.jq hanzoThemePkg registry.hanzoDesktopOpen ];
    text = ''
      set -euo pipefail

      cmd="''${1:-status}"
      shift || true

      case "$cmd" in
        status)
          echo "=== Hanzo OS Status ==="
          echo "Host:      $(hostname) ($(uname -m))"
          echo "Profile:   ''${HANZO_HOST_PROFILE:-generic} (workspace=''${HANZO_WORKSPACE_PROFILE:-personal})"
          echo "Theme:     $(hanzo-theme current 2>/dev/null || echo obsidian)"
          echo "FD Limit:  $(ulimit -n 2>/dev/null || echo unknown)"
          echo "VM/VFS:    ''${HANZO_VM_RUNTIME:-hanzo-vm} / ''${HANZO_VFS_PROVIDER:-hanzoai/vfs}"
          if curl -fsS --max-time 2 http://127.0.0.1:3690/healthz >/dev/null 2>&1; then
            echo "hanzod:    online (http://127.0.0.1:3690)"
          else
            echo "hanzod:    offline (http://127.0.0.1:3690)"
          fi
          if resp="$(curl -fsS --max-time 2 http://127.0.0.1:3695/v1/ai/status 2>/dev/null)"; then
            echo "hanzo-appd: online (mode=$(printf '%s' "$resp" | jq -r '.mode // "unknown"'), model=$(printf '%s' "$resp" | jq -r '.active_model // "none"'))"
          else
            echo "hanzo-appd: offline (http://127.0.0.1:3695)"
          fi
          ;;
        theme)
          exec hanzo-theme "$@"
          ;;
        open)
          exec hanzo-desktop-open "$@"
          ;;
        apps)
          REG="''${XDG_CONFIG_HOME:-$HOME/.config}/hanzo/apps-registry.json"
          [[ -f "$REG" ]] || REG="${registry.appsRegistryJson}"
          jq -r '.apps[] | "\(.number // 0)\t\(.id)\t\(.tier)\t\(.status)\t\(.suite)\t\(.name)"' "$REG"
          ;;
        -h|--help|help)
          cat <<'EOF'
Usage: hanzo-os <command>

Commands:
  status                    Show Hanzo OS host, active theme, hanzod, and hanzo-appd health
  theme <set|cycle|list>    Manage desktop monochrome theme
  open <app-id>             Open a Hanzo app via IAM/entitlement-aware local-first launcher
  apps                      List all apps in the canonical 99-app registry
EOF
          ;;
        *)
          echo "hanzo-os: unknown command '$cmd'" >&2
          exit 2
          ;;
      esac
    '';
  };
in
{
  hanzo-os = hanzoOsCli;
  hanzo-build = hanzoBuildPkg;
  hanzo-desktop-open = registry.hanzoDesktopOpen;
  hanzo-app-launchers = registry.hanzoAppLaunchers;
  hanzo-app-bundles = bundles.hanzoAppBundles;
  hanzo-apps-registry = registry.appsRegistryJson;
  hanzo-theme = hanzoThemePkg;
  hanzo-session = hanzoSessionPkg;
  hanzod = runtime.hanzod;
  hanzo-appd = runtime.hanzoAppd;
  hanzod-standby-bridge = runtime.hanzodStandbyBridge;
  hanzo-ubuntu-compat = compat.hanzoUbuntuCompat;
  default = hanzoOsCli;
}
