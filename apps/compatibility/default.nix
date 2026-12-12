# Distrobox Ubuntu compatibility helper for native NixOS Hanzo OS installations.
# Lets users run unmodified Ubuntu 24.04 APT packages & binaries without breaking Nix purity.
# License: MIT OR Apache-2.0
{ pkgs }:

let
  hanzoUbuntuCompat = pkgs.writeShellApplication {
    name = "hanzo-ubuntu";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      set -euo pipefail

      BOX_NAME="''${HANZO_UBUNTU_BOX:-hanzo-ubuntu}"
      IMAGE="''${HANZO_UBUNTU_IMAGE:-ubuntu:24.04}"

      if ! command -v distrobox >/dev/null 2>&1; then
        echo "hanzo-ubuntu: distrobox is not installed on PATH." >&2
        echo "Enable hanzo.os.ubuntuCompat.enable = true (NixOS) or install distrobox + podman." >&2
        exit 1
      fi

      cmd="''${1:-enter}"
      shift || true

      case "$cmd" in
        init|create)
          exec distrobox create --yes --name "$BOX_NAME" --image "$IMAGE" "$@"
          ;;
        enter)
          if ! distrobox list --no-color 2>/dev/null | grep -q "$BOX_NAME"; then
            distrobox create --yes --name "$BOX_NAME" --image "$IMAGE"
          fi
          exec distrobox enter "$BOX_NAME" -- "$@"
          ;;
        run)
          exec distrobox enter "$BOX_NAME" -- "$@"
          ;;
        export)
          exec distrobox enter "$BOX_NAME" -- distrobox-export "$@"
          ;;
        status)
          exec distrobox list
          ;;
        -h|--help|help)
          cat <<'EOF'
      Usage: hanzo-ubuntu <init|enter|run|export|status> [args...]

      Manages the Distrobox Ubuntu 24.04 compatibility container on Hanzo OS (NixOS).
      EOF
          ;;
        *)
          echo "hanzo-ubuntu: unknown command '$cmd'" >&2
          exit 2
          ;;
      esac
    '';
  };
in
{
  inherit hanzoUbuntuCompat;
}
