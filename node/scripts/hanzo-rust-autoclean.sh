#!/usr/bin/env bash
# hanzo-rust-autoclean — Safe, bounded autoclean for Rust target/ directories,
# dead zccache version stores, and stale Cargo download caches.
#
# Safety invariants:
#   - NEVER touches source trees, .git, ~/.cargo/bin, or active ~/.zccache/v<cur>.
#   - NEVER touches any target/ dir with an open fd or cwd from any live process.
#   - NEVER touches any target/ dir modified in the last 30 minutes when a build
#     tool (cargo/rustc/ld/ld.lld/mold/cc1) is active.
#   - Only removes directories verified as Cargo target dirs (CACHEDIR.TAG,
#     sibling Cargo.toml, or ~/.cache/*-target*).
set -euo pipefail

export PATH="${HOME}/.local/bin:/usr/local/bin:${HOME}/.cargo/bin:/usr/bin:/bin:${PATH:-}"

BUDGET_GB="${RUST_TARGET_BUDGET_GB:-20}"
MAX_AGE_HOURS="${RUST_TARGET_MAX_AGE_HOURS:-48}"
CARGO_CACHE_MAX_DAYS="${CARGO_CACHE_MAX_DAYS:-14}"
SEARCH_ROOTS="${RUST_TARGET_SEARCH_ROOTS:-${HOME}/work:${HOME}/gh-runners:${HOME}/.hanzo-git-runner}"
DRY_RUN="${DRY_RUN:-0}"

log() { printf '[hanzo-rust-autoclean] %s\n' "$*"; }
free_kb() { df -Pk "$HOME" | awk 'NR==2 { print $4 }'; }
dir_mb() { du -sm "$1" 2>/dev/null | awk '{ print $1+0 }'; }

BEFORE_FREE_KB=$(free_kb)
ACTIVE_PATHS=$(mktemp)
trap 'rm -f "$ACTIVE_PATHS"' EXIT

# Snapshot every live process cwd + open fd under $HOME.
{
  find /proc/[0-9]*/cwd -maxdepth 0 -printf '%l\n' 2>/dev/null || true
  find /proc/[0-9]*/fd  -maxdepth 1 -printf '%l\n' 2>/dev/null || true
} | grep "^${HOME}/" | sort -u > "$ACTIVE_PATHS" || true

BUILD_ACTIVE=0
if pgrep -x 'cargo|rustc|ld|ld.lld|mold|cc1' >/dev/null 2>&1; then
  BUILD_ACTIVE=1
fi

is_in_use() {
  local d="$1"
  grep -qF "${d}" "$ACTIVE_PATHS" && return 0
  if [ "$BUILD_ACTIVE" -eq 1 ]; then
    local mtime now
    mtime=$(stat -c '%Y' "$d" 2>/dev/null || echo 0)
    now=$(date +%s)
    if [ $((now - mtime)) -lt 1800 ]; then
      return 0
    fi
  fi
  return 1
}

is_cargo_target() {
  local d="$1"
  [ -d "$d" ] || return 1
  [ -f "${d}/CACHEDIR.TAG" ] && return 0
  [ -f "$(dirname "$d")/Cargo.toml" ] && return 0
  case "$d" in
    "${HOME}/.cache/"*target*) return 0 ;;
  esac
  return 1
}

safe_rm() {
  local d="$1" reason="$2" sz
  sz=$(dir_mb "$d")
  if [ "$DRY_RUN" = "1" ]; then
    log "DRY-RUN would remove ${d} (${sz} MiB) — ${reason}"
  else
    log "removing ${d} (${sz} MiB) — ${reason}"
    chmod -R u+w "$d" 2>/dev/null || true
    rm -rf -- "$d"
  fi
}

# 1. Remove dead old ~/.zccache/v* version stores (keep ONLY active version).
if [ -d "${HOME}/.zccache" ] && command -v zccache >/dev/null 2>&1; then
  CUR_VER=$(zccache --version 2>/dev/null | awk '{print "v"$2}')
  if [ -n "$CUR_VER" ] && [ "$CUR_VER" != "v" ]; then
    for vdir in "${HOME}/.zccache"/v*; do
      [ -d "$vdir" ] || continue
      base=$(basename "$vdir")
      if [ "$base" != "$CUR_VER" ] && ! is_in_use "$vdir"; then
        safe_rm "$vdir" "dead zccache version (${base} != ${CUR_VER})"
      fi
    done
  fi
fi

# 2. Discover all Rust target directories across worktrees, caches, and CI runners.
CANDIDATES=()
IFS=':' read -r -a ROOTS <<< "$SEARCH_ROOTS"
for root in "${ROOTS[@]}"; do
  [ -n "$root" ] && [ -d "$root" ] || continue
  while IFS= read -r d; do
    is_cargo_target "$d" && CANDIDATES+=("$d")
  done < <(find "$root" -maxdepth 4 \( -name .git -o -name node_modules -o -name .venv -o -name vendor -o -name dist -o -name .next \) -prune -o -type d -name target -print -prune 2>/dev/null || true)
done
for d in "${HOME}/.cache/"*target*; do
  [ -d "$d" ] && is_cargo_target "$d" && CANDIDATES+=("$d")
done

NOW=$(date +%s)
MAX_AGE_SECS=$((MAX_AGE_HOURS * 3600))
REMAINING=()

for d in "${CANDIDATES[@]}"; do
  [ -d "$d" ] || continue
  if is_in_use "$d"; then
    log "skip active ${d}"
    continue
  fi

  # Strip bloated incremental caches older than 6h (covered by zccache).
  while IFS= read -r inc; do
    [ -d "$inc" ] || continue
    inc_mtime=$(stat -c '%Y' "$inc" 2>/dev/null || echo "$NOW")
    if [ $((NOW - inc_mtime)) -gt 21600 ]; then
      safe_rm "$inc" "stale incremental cache (>6h; covered by zccache)"
    fi
  done < <(find "$d" -maxdepth 3 -type d -name incremental 2>/dev/null || true)

  latest=$(find "$d" -maxdepth 2 -printf '%T@\n' 2>/dev/null | sort -rn | head -1 | cut -d. -f1)
  latest="${latest:-0}"
  age=$((NOW - latest))

  if [ "$age" -gt "$MAX_AGE_SECS" ]; then
    safe_rm "$d" "inactive target/ ($((age / 3600))h > ${MAX_AGE_HOURS}h)"
  else
    sz=$(dir_mb "$d")
    REMAINING+=("${latest}:${sz}:${d}")
  fi
done

# 3. Enforce hard LRU total Rust target/ budget across remaining inactive dirs.
BUDGET_MB=$((BUDGET_GB * 1024))
TOTAL_MB=0
for item in "${REMAINING[@]}"; do
  sz="${item#*:}"; sz="${sz%%:*}"
  TOTAL_MB=$((TOTAL_MB + sz))
done

if [ "$TOTAL_MB" -gt "$BUDGET_MB" ] && [ "${#REMAINING[@]}" -gt 0 ]; then
  log "remaining Rust target/ total ${TOTAL_MB} MiB > budget ${BUDGET_MB} MiB — LRU evicting oldest"
  while IFS= read -r item; do
    [ "$TOTAL_MB" -le "$BUDGET_MB" ] && break
    sz="${item#*:}"; sz="${sz%%:*}"
    d="${item#*:*:}"
    [ -d "$d" ] || continue
    if is_in_use "$d"; then continue; fi
    safe_rm "$d" "LRU budget enforcement (${TOTAL_MB} MiB > ${BUDGET_MB} MiB)"
    TOTAL_MB=$((TOTAL_MB - sz))
  done < <(printf '%s\n' "${REMAINING[@]}" | sort -n)
fi

# 4. Trim Cargo download archive cache (.crate tarballs) older than CARGO_CACHE_MAX_DAYS.
if [ -d "${HOME}/.cargo/registry/cache" ] && [ "$DRY_RUN" != "1" ]; then
  find "${HOME}/.cargo/registry/cache" -type f -name '*.crate' -mtime "+${CARGO_CACHE_MAX_DAYS}" -delete 2>/dev/null || true
fi

AFTER_FREE_KB=$(free_kb)
RECLAIMED_MB=$(( (AFTER_FREE_KB - BEFORE_FREE_KB) / 1024 ))
log "done: reclaimed ~${RECLAIMED_MB} MiB | free now $((AFTER_FREE_KB / 1024 / 1024)) GiB | remaining target/ ~${TOTAL_MB} MiB (budget ${BUDGET_GB} GiB)"
