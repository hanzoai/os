#!/usr/bin/env bash
# hanzo-build — Bounded bare-metal build wrapper for Hanzo OS.
#
# Runs compiler/build toolchains inside systemd build.slice with lowest CPU
# priority (nice -n 19) and idle I/O scheduling (ionice -c3), while forcing
# RUSTC_WRAPPER="" so no bare-metal zccache-daemon leaks persist on the host.
#
# License: MIT OR Apache-2.0
set -euo pipefail

SLICE="${HANZO_BUILD_SLICE:-build.slice}"
DRY_RUN=0

usage() {
  cat <<'EOF'
Usage: hanzo-build [--slice <slice>] [--dry-run] [--] <command> [args...]

Run a build command inside a cgroup-capped systemd slice (default: build.slice)
with nice -n 19, ionice -c3, and RUSTC_WRAPPER="" (zero zccache-daemon leak).

Options:
  --slice <name>   Systemd slice to run in (default: build.slice)
  --dry-run        Print the resolved command and environment without executing
  -h, --help       Show this help message

Examples:
  hanzo-build cargo build --release
  hanzo-build make -j4
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --slice)
      SLICE="$2"
      shift 2
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      break
      ;;
    -*)
      echo "hanzo-build: unknown option '$1'" >&2
      usage >&2
      exit 2
      ;;
    *)
      break
      ;;
  esac
done

if [[ $# -eq 0 ]]; then
  echo "hanzo-build: missing build command" >&2
  usage >&2
  exit 2
fi

# Prevent bare-metal compiler-wrapper daemon leaks (zccache-daemon / sccache).
export RUSTC_WRAPPER=""
export CARGO_BUILD_RUSTC_WRAPPER=""
export ZCCACHE_DISABLE="1"
unset SCCACHE_SERVER_PORT || true

# Cap parallel Cargo jobs unless explicitly overridden by the caller.
if [[ -z "${CARGO_BUILD_JOBS:-}" ]]; then
  nproc_val="$(nproc 2>/dev/null || echo 4)"
  if [[ "$nproc_val" -gt 4 ]]; then
    export CARGO_BUILD_JOBS="4"
  else
    export CARGO_BUILD_JOBS="$nproc_val"
  fi
fi

# Build the nice + ionice prefix.
PREFIX=(nice -n 19)
if command -v ionice >/dev/null 2>&1; then
  PREFIX+=(ionice -c3)
fi

CMD=("${PREFIX[@]}" "$@")

# Prefer systemd-run --slice=build.slice --scope when systemd is active.
USE_SYSTEMD_RUN=0
SYSTEMD_RUN_ARGS=(--slice="${SLICE}" --scope --same-dir --collect --quiet)
if command -v systemd-run >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
  if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
    USE_SYSTEMD_RUN=1
  elif [[ -n "${XDG_RUNTIME_DIR:-}" && -S "${XDG_RUNTIME_DIR}/systemd/private" ]]; then
    SYSTEMD_RUN_ARGS=(--user "${SYSTEMD_RUN_ARGS[@]}")
    USE_SYSTEMD_RUN=1
  fi
fi

if [[ "$DRY_RUN" -eq 1 ]]; then
  printf 'RUSTC_WRAPPER=%q CARGO_BUILD_RUSTC_WRAPPER=%q ZCCACHE_DISABLE=%q CARGO_BUILD_JOBS=%q\n' \
    "$RUSTC_WRAPPER" "$CARGO_BUILD_RUSTC_WRAPPER" "$ZCCACHE_DISABLE" "$CARGO_BUILD_JOBS"
  if [[ "$USE_SYSTEMD_RUN" -eq 1 ]]; then
    printf 'systemd-run'
    printf ' %q' "${SYSTEMD_RUN_ARGS[@]}" -- "${CMD[@]}"
    printf '\n'
  else
    printf '%q' "${CMD[0]}"
    if [[ "${#CMD[@]}" -gt 1 ]]; then
      printf ' %q' "${CMD[@]:1}"
    fi
    printf '\n'
  fi
  exit 0
fi

if [[ "$USE_SYSTEMD_RUN" -eq 1 ]]; then
  exec systemd-run "${SYSTEMD_RUN_ARGS[@]}" -- "${CMD[@]}"
else
  exec "${CMD[@]}"
fi
