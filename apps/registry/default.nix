# Pure-Nix bridge for the canonical Hanzo 99-app catalog (hanzo-inc/app#779).
# Generates open-source .desktop launchers, Quickshell apps-registry.json, and hanzo-desktop-open.
# Paid access is strictly enforced by IAM + Entitlement service + hanzod + Cloud ingress.
# License: MIT OR Apache-2.0
{ pkgs }:

let
  inherit (pkgs) lib;
  catalog = builtins.fromJSON (builtins.readFile ./app-catalog.json);
  apps = catalog.apps;

  normalizedApps = map (app: {
    inherit (app) id name url status;
    suite = app.suite or "Hanzo";
    tier = app.tier or "free";
    hip = app.hip or "";
    number = app.number or 0;
    workspaceRoute = app.workspaceRoute or "/${app.id}";
    embedMode = app.embedMode or "redirect";
    desktopFile = "hanzo-app-${app.id}.desktop";
  }) apps;

  appsRegistryJson = pkgs.writeText "hanzo-apps-registry.json" (builtins.toJSON {
    version = catalog.version or "1.0.0";
    source = catalog.source or "https://hanzo.app/.well-known/app-catalog.json";
    entitlementOwner = "iam+entitlement-service+hanzod+cloud-ingress";
    count = builtins.length normalizedApps;
    apps = normalizedApps;
  });

  # Opens a Hanzo app via local hanzo-appd (/apps/<id>/) when locally installed AND entitled.
  # Strict local-only by default in private/offline mode; remote https://hanzo.app/<id> requires --remote or HANZO_ALLOW_REMOTE=1.
  hanzoDesktopOpen = pkgs.writeShellApplication {
    name = "hanzo-desktop-open";
    runtimeInputs = [ pkgs.curl pkgs.jq pkgs.xdg-utils ];
    text = ''
      set -euo pipefail

      if [[ $# -lt 1 ]]; then
        echo "Usage: hanzo-desktop-open <app-id> [--print-url] [--remote]" >&2
        exit 2
      fi

      APP_ID="$1"
      shift
      PRINT_ONLY=0
      ALLOW_REMOTE="''${HANZO_ALLOW_REMOTE:-0}"
      for arg in "$@"; do
        case "$arg" in
          --print-url) PRINT_ONLY=1 ;;
          --remote) ALLOW_REMOTE=1 ;;
          *) echo "hanzo-desktop-open: unknown flag '$arg'" >&2; exit 2 ;;
        esac
      done

      HANZO_APPD_URL="''${HANZO_APPD_URL:-http://127.0.0.1:3695}"
      CATALOG_PATH="''${XDG_CONFIG_HOME:-$HOME/.config}/hanzo/apps-registry.json"
      if [[ ! -f "$CATALOG_PATH" ]]; then
        CATALOG_PATH="${appsRegistryJson}"
      fi

      APP_JSON="$(jq -ce --arg id "$APP_ID" '.apps[] | select(.id == $id)' "$CATALOG_PATH" 2>/dev/null || true)"
      if [[ -z "$APP_JSON" ]]; then
        echo "hanzo-desktop-open: unknown app id '$APP_ID'" >&2
        exit 1
      fi

      TIER="$(printf '%s' "$APP_JSON" | jq -r '.tier // "founders"')"
      ROUTE="$(printf '%s' "$APP_JSON" | jq -r '.workspaceRoute // ("/" + .id)')"
      CLOUD_URL="https://hanzo.app''${ROUTE}"

      if ! ENT="$(curl -fsS --max-time 2 "''${HANZO_APPD_URL}/v1/entitlements/check?app=''${APP_ID}" 2>/dev/null)"; then
        if [[ "$ALLOW_REMOTE" == "1" ]]; then
          TARGET_URL="$CLOUD_URL"
        else
          echo "hanzo-desktop-open: hanzo-appd unavailable at ''${HANZO_APPD_URL} (pass --remote to opt into hosted launch)" >&2
          exit 1
        fi
      else
        ALLOWED="$(printf '%s' "$ENT" | jq -r '.allowed // false')"
        LOCAL_INSTALLED="$(printf '%s' "$ENT" | jq -r '.local_installed // false')"
        if [[ "$ALLOWED" != "true" ]]; then
          if [[ "$ALLOW_REMOTE" == "1" ]]; then
            TARGET_URL="$CLOUD_URL"
          else
            echo "hanzo-desktop-open: '$APP_ID' requires IAM entitlement (tier=$TIER); blocked in local-only mode" >&2
            exit 3
          fi
        elif [[ "$LOCAL_INSTALLED" != "true" ]]; then
          if [[ "$ALLOW_REMOTE" == "1" ]]; then
            TARGET_URL="$CLOUD_URL"
          else
            echo "hanzo-desktop-open: '$APP_ID' is not installed locally (pass --remote to opt into hosted launch)" >&2
            exit 4
          fi
        else
          TARGET_URL="''${HANZO_APPD_URL}/apps/''${APP_ID}/"
        fi
      fi

      if [[ "$PRINT_ONLY" == "1" ]]; then
        printf '%s\n' "$TARGET_URL"
        exit 0
      fi

      if [[ -n "''${DISPLAY:-}" || -n "''${WAYLAND_DISPLAY:-}" ]]; then
        exec xdg-open "$TARGET_URL"
      else
        printf '%s\n' "$TARGET_URL"
      fi
    '';
  };

  makeDesktopFile = app:
    let
      suite = app.suite or "Hanzo";
      tier = app.tier or "free";
      hip = app.hip or "";
      hipTag = lib.optionalString (hip != "") " [${hip}]";
      keywords = lib.toLower (builtins.replaceStrings [ " " "&" ] [ ";" "" ] suite);
    in
    ''
      [Desktop Entry]
      Type=Application
      Version=1.5
      Name=${app.name}
      GenericName=Hanzo ${suite}
      Comment=${app.name} (${suite}, ${tier})${hipTag}
      Exec=${hanzoDesktopOpen}/bin/hanzo-desktop-open ${app.id}
      Terminal=false
      Icon=applications-internet
      Categories=Network;Hanzo;
      Keywords=hanzo;${app.id};${keywords};${tier};
      X-Hanzo-App-Id=${app.id}
      X-Hanzo-Suite=${suite}
      X-Hanzo-Tier=${tier}
      X-Hanzo-Status=${app.status or "beta"}
    '';

  hanzoAppLaunchers = pkgs.runCommand "hanzo-app-launchers" { } ''
    mkdir -p "$out/share/applications" "$out/share/hanzo"
    cp ${appsRegistryJson} "$out/share/hanzo/apps-registry.json"
    ${lib.concatMapStringsSep "\n" (app: ''
      cat > "$out/share/applications/hanzo-app-${app.id}.desktop" <<'HANZO_DESKTOP_EOF'
      ${makeDesktopFile app}
      HANZO_DESKTOP_EOF
    '') apps}
  '';
in
{
  inherit catalog apps appsRegistryJson hanzoDesktopOpen hanzoAppLaunchers;
}
