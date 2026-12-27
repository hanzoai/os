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

      run_privileged() {
        if [[ "''${EUID:-$(id -u)}" -eq 0 ]]; then
          exec "$@"
        else
          exec sudo "$@"
        fi
      }

      resolve_flake_ref() {
        local ref="''${1:-}"
        local default_base="''${HANZO_OS_FLAKE:-github:hanzoai/os}"
        local default_profile="''${HANZO_HOST_PROFILE:-hanzo-os}"
        if [[ -z "$ref" ]]; then
          printf '%s#%s\n' "$default_base" "$default_profile"
        elif [[ "$ref" == *"#"* ]]; then
          printf '%s\n' "$ref"
        else
          printf '%s#%s\n' "$default_base" "$ref"
        fi
      }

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
        switch)
          dry_run=0
          mode="auto"
          flake_arg=""
          extra_args=()
          while [[ $# -gt 0 ]]; do
            case "$1" in
              --dry-run) dry_run=1; shift ;;
              --system) mode="system"; shift ;;
              --home) mode="home"; shift ;;
              --flake)
                [[ $# -ge 2 ]] || { echo "hanzo-os switch: missing value for --flake" >&2; exit 2; }
                flake_arg="$2"; shift 2 ;;
              --) shift; extra_args+=("$@"); break ;;
              -*) extra_args+=("$1"); shift ;;
              *)
                if [[ -z "$flake_arg" ]]; then
                  flake_arg="$1"
                else
                  extra_args+=("$1")
                fi
                shift ;;
            esac
          done
          target="$(resolve_flake_ref "$flake_arg")"
          if [[ "$mode" == "auto" ]]; then
            if command -v nixos-rebuild >/dev/null 2>&1 && [[ -d /run/current-system ]]; then
              mode="system"
            else
              mode="home"
            fi
          fi
          if [[ "$mode" == "system" ]]; then
            switch_cmd=(nixos-rebuild switch --flake "$target" "''${extra_args[@]}")
            if [[ "$dry_run" -eq 1 ]]; then
              printf '[dry-run] %s\n' "''${switch_cmd[*]}"
              exit 0
            fi
            run_privileged "''${switch_cmd[@]}"
          else
            if command -v home-manager >/dev/null 2>&1; then
              switch_cmd=(home-manager switch --flake "$target" "''${extra_args[@]}")
            else
              switch_cmd=(nix --extra-experimental-features "nix-command flakes" run home-manager/release-25.05 -- switch --flake "$target" "''${extra_args[@]}")
            fi
            if [[ "$dry_run" -eq 1 ]]; then
              printf '[dry-run] %s\n' "''${switch_cmd[*]}"
              exit 0
            fi
            exec "''${switch_cmd[@]}"
          fi
          ;;
        install)
          dry_run=0
          root_dir="/mnt"
          flake_arg=""
          extra_args=()
          while [[ $# -gt 0 ]]; do
            case "$1" in
              --dry-run) dry_run=1; shift ;;
              --root)
                [[ $# -ge 2 ]] || { echo "hanzo-os install: missing value for --root" >&2; exit 2; }
                root_dir="$2"; shift 2 ;;
              --flake)
                [[ $# -ge 2 ]] || { echo "hanzo-os install: missing value for --flake" >&2; exit 2; }
                flake_arg="$2"; shift 2 ;;
              --) shift; extra_args+=("$@"); break ;;
              -*) extra_args+=("$1"); shift ;;
              *)
                if [[ -z "$flake_arg" ]]; then
                  flake_arg="$1"
                else
                  extra_args+=("$1")
                fi
                shift ;;
            esac
          done
          target="$(resolve_flake_ref "$flake_arg")"
          install_cmd=(nixos-install --root "$root_dir" --flake "$target" "''${extra_args[@]}")
          if [[ "$dry_run" -eq 1 ]]; then
            printf '[dry-run] %s\n' "''${install_cmd[*]}"
            exit 0
          fi
          if ! command -v nixos-install >/dev/null 2>&1; then
            echo "hanzo-os install: native installer tool not found on PATH (boot from Hanzo OS live ISO)" >&2
            exit 1
          fi
          run_privileged "''${install_cmd[@]}"
          ;;
        rollback)
          dry_run=0
          mode="auto"
          while [[ $# -gt 0 ]]; do
            case "$1" in
              --dry-run) dry_run=1; shift ;;
              --system) mode="system"; shift ;;
              --home) mode="home"; shift ;;
              *) echo "hanzo-os rollback: unknown option '$1'" >&2; exit 2 ;;
            esac
          done
          if [[ "$mode" == "auto" ]]; then
            if command -v nixos-rebuild >/dev/null 2>&1 && [[ -d /run/current-system ]]; then
              mode="system"
            else
              mode="home"
            fi
          fi
          if [[ "$mode" == "system" ]]; then
            rb_cmd=(nixos-rebuild switch --rollback)
            if [[ "$dry_run" -eq 1 ]]; then
              printf '[dry-run] %s\n' "''${rb_cmd[*]}"
              exit 0
            fi
            run_privileged "''${rb_cmd[@]}"
          else
            if [[ "$dry_run" -eq 1 ]]; then
              echo "[dry-run] roll back previous Hanzo OS Home Manager generation"
              exit 0
            fi
            if command -v home-manager >/dev/null 2>&1; then
              gen_path="$(home-manager generations | sed -n '2p' | awk '{print $7}')"
              if [[ -z "''${gen_path:-}" || ! -x "''${gen_path}/activate" ]]; then
                echo "hanzo-os rollback: no previous Home Manager generation found" >&2
                exit 1
              fi
              exec "''${gen_path}/activate"
            else
              exec nix profile rollback
            fi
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
  switch [target]           Activate a Hanzo OS system or overlay profile (e.g. hanzo-bc250)
  install [target]          Install Hanzo OS onto a mounted target root (--root /mnt)
  rollback                  Roll back to the previous Hanzo OS generation atomically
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
  hanzo-linux-compat = compat.hanzoLinuxCompat;
  default = hanzoOsCli;
}
