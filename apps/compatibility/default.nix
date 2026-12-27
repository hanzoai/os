# Distrobox generic Linux OCI container compatibility helper for native Hanzo OS installations.
# Lets users run unmodified Linux OCI container packages & binaries without breaking declarative system purity.
# License: MIT OR Apache-2.0
{ pkgs }:

let
  hanzoLinuxCompat = pkgs.writeShellApplication {
    name = "hanzo-linux";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      set -euo pipefail

      BOX_NAME="''${HANZO_LINUX_BOX:-hanzo-linux}"
      IMAGE="''${HANZO_LINUX_IMAGE:-debian:stable-slim}"

      if ! command -v distrobox >/dev/null 2>&1; then
        echo "hanzo-linux: distrobox is not installed on PATH." >&2
        echo "Enable hanzo.os.linuxCompat.enable = true (Hanzo OS) or install distrobox + podman." >&2
        exit 1
      fi

      cmd="''${1:-enter}"
      shift || true

      case "$cmd" in
        init|create)
          exec distrobox create --yes --name "$BOX_NAME" --image "$IMAGE" "$@"
          ;;
        enter)
          if ! grep -q "$BOX_NAME" < <(distrobox list --no-color 2>/dev/null); then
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
      Usage: hanzo-linux <init|enter|run|export|status> [args...]

      Manages the Distrobox Linux OCI compatibility container on Hanzo OS.
      Override the container image with HANZO_LINUX_IMAGE (default: debian:stable-slim).
      EOF
          ;;
        *)
          echo "hanzo-linux: unknown command '$cmd'" >&2
          exit 2
          ;;
      esac
    '';
  };
in
{
  inherit hanzoLinuxCompat;
}
