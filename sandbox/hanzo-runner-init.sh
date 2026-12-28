#!/bin/sh
# Unified Native Hanzo OS Runner entrypoint (/bin/hanzo-runner-init).
#
# Runs as PID 1's direct child under tini inside a native hanzo-vm microVM and
# powers all execution workloads from one sovereign Hanzo OS closure:
#   1. CI (hanzo-ci): detects Factory runner env or runner subcommands,
#      wires Pure-PQ CA trust + zap+unix:///run/hanzo-broker/broker.sock,
#      enforces :host native VM execution (zero Docker), and execs runner.
#   2. CD, OCI Builds & GitOps (hanzo-cd / hanzo-build): runs runner oci-push,
#      kubectl, skopeo against Pure-PQ https://oci.zt, git, openssh.
#   3. Agentic Sandboxes (/v1/dev, /v1/agent, hanzo dev): prepares writable
#      /data, /work, /tmp for uid=1000 and idles cleanly on `sleep infinity`.
set -eu

fail() {
  printf 'hanzo-runner-init: error: %s\n' "$*" >&2
  exit 1
}

reject_insecure_endpoint() {
  var_name=$1
  var_val=$2
  [ -n "$var_val" ] || return 0
  case "$var_val" in
    http:*|HTTP:*)
      fail "$var_name refuses plaintext HTTP ($var_val); use Pure-PQ TLS https:// or zap+unix://"
      ;;
  esac
  case "$var_val" in
    *.[s]vc|*.[s]vc/*|*.[s]vc:*|*.[s]vc.*)
      fail "$var_name refuses legacy Kubernetes internal DNS ($var_val); use native .zt"
      ;;
  esac
}

# 1. Pure-PQ ZAP & TLS CA trust + bounded build defaults + /cache detection.
export HANZO_VM_RUNTIME="${HANZO_VM_RUNTIME:-hanzo-vm}"
export HANZO_OCI_REGISTRY="${HANZO_OCI_REGISTRY:-https://oci.zt}"
export HANZO_PQ_CA_CERT="${HANZO_PQ_CA_CERT:-/etc/hanzo/pq-zap-tls/ca.crt}"
export SSL_CERT_DIR="${SSL_CERT_DIR:-/etc/ssl/certs:/etc/hanzo/pq-zap-tls}"
export GOFLAGS="${GOFLAGS:--p=2}"
export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-2}"

if [ -d "/cache" ]; then
  export GOMODCACHE="${GOMODCACHE:-/cache/gomod}"
  export PNPM_STORE_PATH="${PNPM_STORE_PATH:-/cache/pnpm}"
fi

base_ca="${SSL_CERT_FILE:-/etc/ssl/certs/ca-bundle.crt}"
if [ -r "$HANZO_PQ_CA_CERT" ]; then
  merged_ca="${TMPDIR:-/tmp}/hanzo-pq-ca-bundle.crt"
  if [ -r "$base_ca" ] && [ "$base_ca" != "$HANZO_PQ_CA_CERT" ]; then
    cat "$base_ca" "$HANZO_PQ_CA_CERT" > "$merged_ca"
  else
    cat "$HANZO_PQ_CA_CERT" > "$merged_ca"
  fi
  chmod 0644 "$merged_ca" 2>/dev/null || true
  export SSL_CERT_FILE="$merged_ca"
  export GIT_SSL_CAINFO="$merged_ca"
  export CURL_CA_BUNDLE="$merged_ca"
  export REQUESTS_CA_BUNDLE="$merged_ca"
  export NODE_EXTRA_CA_CERTS="$HANZO_PQ_CA_CERT"
elif [ -r "$base_ca" ]; then
  export SSL_CERT_FILE="$base_ca"
  export GIT_SSL_CAINFO="${GIT_SSL_CAINFO:-$base_ca}"
fi

# 2. Enforce zero plain HTTP and zero .svc DNS across all configured endpoints.
reject_insecure_endpoint "HANZO_OCI_REGISTRY" "${HANZO_OCI_REGISTRY:-}"
reject_insecure_endpoint "RUNNER_INSTANCE_URL" "${RUNNER_INSTANCE_URL:-}"
reject_insecure_endpoint "RUNNER_URL" "${RUNNER_URL:-}"
reject_insecure_endpoint "HANZO_RUNNER_BROKER" "${HANZO_RUNNER_BROKER:-}"

# 3. Ensure writable workspace, state, temp directories, bounded guest linker
#    parallelism, and shared read-only /cache mounts when present.
export HOME="${HOME:-/home/sandbox}"
export GOFLAGS="${GOFLAGS:--p=2}"
export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-2}"
[ -d /cache/gomod ] && export GOMODCACHE="${GOMODCACHE:-/cache/gomod}"
[ -d /cache/cargo ] && export CARGO_HOME="${CARGO_HOME:-/cache/cargo}"
[ -d /cache/pnpm ] && export PNPM_STORE_DIR="${PNPM_STORE_DIR:-/cache/pnpm}"
for d in \
  "${TMPDIR:-/tmp}" \
  "${HANZO_WORK_DIR:-/work}" \
  "${HANZO_DATA_DIR:-/data}" \
  "${HOME}/.local/bin" \
  "${HOME}/.cache" \
  "${HOME}/.config"; do
  if [ ! -d "$d" ]; then
    mkdir -p "$d" 2>/dev/null || true
  fi
done

resolve_runner() {
  if [ -n "${HANZO_RUNNER_BIN:-}" ] && [ -x "${HANZO_RUNNER_BIN}" ]; then
    printf '%s\n' "${HANZO_RUNNER_BIN}"
    return 0
  fi
  for candidate in \
    "$(command -v runner 2>/dev/null || true)" \
    /usr/local/bin/runner \
    /bin/runner \
    /run/hanzo-bin/runner \
    "${HOME}/.local/bin/runner"; do
    if [ -n "$candidate" ] && [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  fail "runner binary not found on PATH, /usr/local/bin/runner, /bin/runner, or /run/hanzo-bin/runner"
}

normalize_host_labels() {
  raw_labels=$1
  out=""
  old_ifs=$IFS
  IFS=','
  for item in $raw_labels; do
    IFS=$old_ifs
    trimmed=$(printf '%s' "$item" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    [ -n "$trimmed" ] || continue
    case "$trimmed" in
      *:docker*|*:podman*)
        fail "container-in-container label '$trimmed' is forbidden on hanzo-vm; use :host native execution"
        ;;
      *:host)
        entry="$trimmed"
        ;;
      *:*)
        fail "unsupported executor in label '$trimmed'; only :host native hanzo-vm execution is permitted"
        ;;
      *)
        entry="${trimmed}:host"
        ;;
    esac
    if [ -z "$out" ]; then
      out="$entry"
    else
      out="${out},${entry}"
    fi
  done
  IFS=$old_ifs
  printf '%s\n' "$out"
}

# 4. Direct runner subcommand or explicit CD/OCI/GitOps/command execution.
if [ "$#" -gt 0 ]; then
  case "$1" in
    runner|hanzo-runner)
      shift
      runner_bin=$(resolve_runner)
      exec "$runner_bin" "$@"
      ;;
    broker|register|daemon|exec|oci-push|cache-server|generate-config)
      if [ "$1" = "broker" ]; then
        export HANZO_RUNNER_BROKER_ADDR="${HANZO_RUNNER_BROKER_ADDR:-zap+unix:///run/hanzo-broker/broker.sock}"
        reject_insecure_endpoint "HANZO_RUNNER_BROKER_ADDR" "$HANZO_RUNNER_BROKER_ADDR"
      fi
      runner_bin=$(resolve_runner)
      exec "$runner_bin" "$@"
      ;;
  esac

  if [ "$*" != "sleep infinity" ]; then
    exec "$@"
  fi
fi

# 5. Auto-detect Factory CI runner mode vs. interactive /v1/dev & /v1/agent sandbox.
if [ -n "${RUNNER_INSTANCE_URL:-}${RUNNER_URL:-}${HANZO_RUNNER_BROKER:-}${RUNNER_LABELS:-}${RUNNER_REGISTRATION_TOKEN:-}" ]; then
  if [ -n "${HANZO_IAM_ISSUER:-}${HANZO_IAM_ASSERTION:-}" ]; then
    fail "job runner container must not hold HANZO_IAM_ISSUER or HANZO_IAM_ASSERTION; credentials belong exclusively to the broker"
  fi

  export RUNNER_INSTANCE_URL="${RUNNER_INSTANCE_URL:-${RUNNER_URL:-}}"
  export RUNNER_URL="${RUNNER_URL:-${RUNNER_INSTANCE_URL:-}}"
  [ -n "$RUNNER_INSTANCE_URL" ] || fail "RUNNER_INSTANCE_URL (or RUNNER_URL) is required in CI runner mode"
  reject_insecure_endpoint "RUNNER_INSTANCE_URL" "$RUNNER_INSTANCE_URL"

  if [ -z "${RUNNER_REGISTRATION_TOKEN:-}" ]; then
    export HANZO_RUNNER_BROKER="${HANZO_RUNNER_BROKER:-zap+unix:///run/hanzo-broker/broker.sock}"
  fi
  if [ -n "${HANZO_RUNNER_BROKER:-}" ]; then
    if [ -n "${RUNNER_REGISTRATION_TOKEN:-}" ]; then
      fail "RUNNER_REGISTRATION_TOKEN must not be set alongside HANZO_RUNNER_BROKER"
    fi
    reject_insecure_endpoint "HANZO_RUNNER_BROKER" "$HANZO_RUNNER_BROKER"
    case "$HANZO_RUNNER_BROKER" in
      zap+unix:///*|unix:///*|https://*) ;;
      *)
        fail "HANZO_RUNNER_BROKER ($HANZO_RUNNER_BROKER) must use zap+unix:///path or Pure-PQ https://"
        ;;
    esac
  fi

  arch_tag=$(uname -m 2>/dev/null | sed 's/x86_64/amd64/;s/aarch64/arm64/')
  raw_labels="${RUNNER_LABELS:-linux-${arch_tag}}"
  export RUNNER_LABELS="$(normalize_host_labels "$raw_labels")"
  export RUNNER_NAME="${RUNNER_NAME:-$(hostname 2>/dev/null || echo hanzo-runner)}"

  sock_path=""
  case "${HANZO_RUNNER_BROKER:-}" in
    zap+unix:///*) sock_path="${HANZO_RUNNER_BROKER#zap+unix://}" ;;
    unix:///*)     sock_path="${HANZO_RUNNER_BROKER#unix://}" ;;
  esac
  if [ -n "$sock_path" ]; then
    [ -S "$sock_path" ] || fail "broker ZAP unix socket $sock_path is not ready"
  fi

  runner_bin=$(resolve_runner)
  data_dir="${HANZO_DATA_DIR:-/data}"
  mkdir -p "$data_dir"
  cd "$data_dir"

  state_file="${RUNNER_STATE_FILE:-.runner}"
  if [ ! -s "$state_file" ]; then
    set -- register \
      --instance "$RUNNER_INSTANCE_URL" \
      --name "$RUNNER_NAME" \
      --labels "$RUNNER_LABELS" \
      --no-interactive
    if [ -n "${CONFIG_FILE:-}" ]; then
      set -- "$@" --config "$CONFIG_FILE"
    fi
    if [ -n "${RUNNER_OWNER:-}" ]; then
      set -- "$@" --owner "$RUNNER_OWNER"
    fi
    case "${RUNNER_EPHEMERAL:-}" in
      1|true|TRUE|yes|YES) set -- "$@" --ephemeral ;;
    esac

    "$runner_bin" "$@" || fail "failed to register runner"
  fi

  set -- daemon
  if [ -n "${CONFIG_FILE:-}" ]; then
    set -- "$@" --config "$CONFIG_FILE"
  fi
  case "${RUNNER_ONCE:-}${RUNNER_EPHEMERAL:-}" in
    *1*|*true*|*TRUE*|*yes*|*YES*) set -- "$@" --once ;;
  esac
  exec "$runner_bin" "$@"
fi

# 6. Interactive Agentic Sandbox (/v1/dev, /v1/agent) idle session.
exec sleep infinity
