#!/bin/sh
# Unified Native Hanzo OS Runner entrypoint (/bin/hanzo-runner-init).
#
# Runs as PID 1's direct child under tini inside a native hanzo-vm microVM and
# powers all three execution workloads from one reproducible Nix closure:
#   1. CI (hanzo-ci): detects Factory runner env or git-runner subcommands,
#      wires Pure-PQ CA trust + zap+unix:///run/hanzo-broker/broker.sock,
#      enforces :host native VM execution (zero Docker), and execs git-runner.
#   2. CD & GitOps (hanzo-cd / hanzo-build): runs explicit commands (kubectl,
#      skopeo against Pure-PQ https://oci.zt, git, openssh) with PQ TLS wired.
#   3. Agentic Coding (/v1/dev, /v1/agent, hanzo dev): prepares writable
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
    *.svc|*.svc/*|*.svc:*|*.svc.*)
      fail "$var_name refuses legacy Kubernetes .svc DNS ($var_val); use native .zt"
      ;;
  esac
}

# 1. Pure-PQ ZAP & TLS CA trust wiring.
export HANZO_VM_RUNTIME="${HANZO_VM_RUNTIME:-hanzo-vm}"
export HANZO_OCI_REGISTRY="${HANZO_OCI_REGISTRY:-https://oci.zt}"
export HANZO_PQ_CA_CERT="${HANZO_PQ_CA_CERT:-/etc/hanzo/pq-zap-tls/ca.crt}"
export SSL_CERT_DIR="${SSL_CERT_DIR:-/etc/ssl/certs:/etc/hanzo/pq-zap-tls}"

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
reject_insecure_endpoint "GIT_RUNNER_URL" "${GIT_RUNNER_URL:-}"
reject_insecure_endpoint "GIT_INSTANCE_URL" "${GIT_INSTANCE_URL:-}"
reject_insecure_endpoint "HANZO_RUNNER_BROKER" "${HANZO_RUNNER_BROKER:-}"

# 3. Ensure writable workspace, state, and temp directories for non-root uid=1000.
export HOME="${HOME:-/home/sandbox}"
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

resolve_git_runner() {
  if [ -n "${HANZO_GIT_RUNNER_BIN:-}" ] && [ -x "${HANZO_GIT_RUNNER_BIN}" ]; then
    printf '%s\n' "${HANZO_GIT_RUNNER_BIN}"
    return 0
  fi
  for candidate in \
    "$(command -v git-runner 2>/dev/null || true)" \
    /usr/local/bin/git-runner \
    /bin/git-runner \
    /run/hanzo-bin/git-runner \
    "${HOME}/.local/bin/git-runner"; do
    if [ -n "$candidate" ] && [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  fail "git-runner binary not found on PATH or /run/hanzo-bin/git-runner"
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

# 4. Direct git-runner subcommand or explicit CD/GitOps/command execution.
if [ "$#" -gt 0 ]; then
  case "$1" in
    git-runner|hanzo-runner)
      shift
      runner_bin=$(resolve_git_runner)
      exec "$runner_bin" "$@"
      ;;
    broker|register|daemon|exec|cache-server|generate-config)
      if [ "$1" = "broker" ]; then
        export HANZO_RUNNER_BROKER_ADDR="${HANZO_RUNNER_BROKER_ADDR:-zap+unix:///run/hanzo-broker/broker.sock}"
        reject_insecure_endpoint "HANZO_RUNNER_BROKER_ADDR" "$HANZO_RUNNER_BROKER_ADDR"
      fi
      runner_bin=$(resolve_git_runner)
      exec "$runner_bin" "$@"
      ;;
  esac

  if [ "$*" != "sleep infinity" ]; then
    exec "$@"
  fi
fi

# 5. Auto-detect Factory CI runner mode vs. interactive /v1/dev & /v1/agent sandbox.
if [ -n "${GIT_RUNNER_URL:-}${GIT_INSTANCE_URL:-}${HANZO_RUNNER_BROKER:-}${RUNNER_LABELS:-}${GIT_RUNNER_LABELS:-}" ]; then
  if [ -n "${HANZO_IAM_ISSUER:-}${HANZO_IAM_ASSERTION:-}" ]; then
    fail "job runner container must not hold HANZO_IAM_ISSUER or HANZO_IAM_ASSERTION; credentials belong exclusively to the broker"
  fi

  export GIT_INSTANCE_URL="${GIT_INSTANCE_URL:-${GIT_RUNNER_URL:-}}"
  export GIT_RUNNER_URL="${GIT_RUNNER_URL:-${GIT_INSTANCE_URL:-}}"
  [ -n "$GIT_INSTANCE_URL" ] || fail "GIT_INSTANCE_URL (or GIT_RUNNER_URL) is required in CI runner mode"
  reject_insecure_endpoint "GIT_INSTANCE_URL" "$GIT_INSTANCE_URL"

  export HANZO_RUNNER_BROKER="${HANZO_RUNNER_BROKER:-zap+unix:///run/hanzo-broker/broker.sock}"
  reject_insecure_endpoint "HANZO_RUNNER_BROKER" "$HANZO_RUNNER_BROKER"
  case "$HANZO_RUNNER_BROKER" in
    zap+unix:///*|unix:///*|https://*) ;;
    *)
      fail "HANZO_RUNNER_BROKER ($HANZO_RUNNER_BROKER) must use zap+unix:///path or Pure-PQ https://"
      ;;
  esac

  arch_tag=$(uname -m 2>/dev/null | sed 's/x86_64/amd64/;s/aarch64/arm64/')
  raw_labels="${GIT_RUNNER_LABELS:-${RUNNER_LABELS:-linux-${arch_tag}}}"
  export GIT_RUNNER_LABELS="$(normalize_host_labels "$raw_labels")"
  export RUNNER_LABELS="$GIT_RUNNER_LABELS"
  export GIT_RUNNER_NAME="${GIT_RUNNER_NAME:-${RUNNER_NAME:-$(hostname 2>/dev/null || echo hanzo-runner)}}"

  # Wait for the broker Unix socket when running beside a native sidecar broker.
  sock_path=""
  case "$HANZO_RUNNER_BROKER" in
    zap+unix:///*) sock_path="${HANZO_RUNNER_BROKER#zap+unix://}" ;;
    unix:///*)     sock_path="${HANZO_RUNNER_BROKER#unix://}" ;;
  esac
  if [ -n "$sock_path" ]; then
    max_wait="${HANZO_BROKER_WAIT_SECS:-30}"
    waited=0
    while [ ! -S "$sock_path" ] && [ "$waited" -lt "$max_wait" ]; do
      sleep 1
      waited=$((waited + 1))
    done
    [ -S "$sock_path" ] || fail "broker ZAP unix socket $sock_path did not appear within ${max_wait}s"
  fi

  runner_bin=$(resolve_git_runner)
  data_dir="${HANZO_DATA_DIR:-/data}"
  mkdir -p "$data_dir"
  cd "$data_dir"

  state_file="${RUNNER_STATE_FILE:-.runner}"
  if [ ! -s "$state_file" ]; then
    set -- register \
      --instance "$GIT_INSTANCE_URL" \
      --name "$GIT_RUNNER_NAME" \
      --labels "$GIT_RUNNER_LABELS" \
      --no-interactive
    if [ -n "${CONFIG_FILE:-}" ]; then
      set -- "$@" --config "$CONFIG_FILE"
    fi
    if [ -n "${GIT_RUNNER_OWNER:-}" ]; then
      set -- "$@" --owner "$GIT_RUNNER_OWNER"
    fi
    case "${GIT_RUNNER_EPHEMERAL:-}" in
      1|true|TRUE|yes|YES) set -- "$@" --ephemeral ;;
    esac

    max_attempts="${GIT_MAX_REG_ATTEMPTS:-10}"
    attempt=0
    registered=0
    while [ "$attempt" -lt "$max_attempts" ]; do
      attempt=$((attempt + 1))
      if "$runner_bin" "$@"; then
        registered=1
        break
      fi
      if [ "$attempt" -lt "$max_attempts" ]; then
        sleep "${GIT_REG_RETRY_SECS:-2}"
      fi
    done
    [ "$registered" -eq 1 ] || fail "failed to register runner after ${max_attempts} attempt(s)"
  fi

  set -- daemon
  if [ -n "${CONFIG_FILE:-}" ]; then
    set -- "$@" --config "$CONFIG_FILE"
  fi
  case "${GIT_RUNNER_ONCE:-}${GIT_RUNNER_EPHEMERAL:-}" in
    *1*|*true*|*TRUE*|*yes*|*YES*) set -- "$@" --once ;;
  esac
  exec "$runner_bin" "$@"
fi

# 6. Interactive Agentic Coding (/v1/dev, /v1/agent) idle session.
exec sleep infinity
