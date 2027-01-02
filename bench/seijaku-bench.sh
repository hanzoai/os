#!/usr/bin/env bash
# HIP-1656 Project Seijaku paired benchmark harness (os1/browser1 vs os2/browser2).
# Zero Python; emits deterministic hanzo.seijaku.bench_receipt.v1 JSON receipts.
#
# Usage:
#   ./bench/seijaku-bench.sh s1 --arm os1 --vm hanzo-vm --runs 30 [--out receipt.json]
#   ./bench/seijaku-bench.sh s4 --arm browser1_blink|browser1_firefox|browser2_ladybird \
#       --browser hanzo-browser --url http://127.0.0.1:18080/ --runs 10 [--out receipt.json]
set -euo pipefail

TRACK="${1:-}"
[ -n "$TRACK" ] || { echo "usage: $0 <s1|s4> [options]" >&2; exit 2; }
shift

ARM=""
VM_BIN="${HANZO_VM_BIN:-hanzo-vm}"
BROWSER_BIN="${HANZO_BROWSER_BIN:-hanzo-browser}"
URL=""
RUNS=10
CPUS=2
MEM_MB=512
OUT_FILE=""
REPO_SHA="${SEIJAKU_REPO_SHA:-unknown}"

while [ $# -gt 0 ]; do
  case "$1" in
    --arm)      ARM="$2"; shift 2 ;;
    --vm)       VM_BIN="$2"; shift 2 ;;
    --browser)  BROWSER_BIN="$2"; shift 2 ;;
    --url)      URL="$2"; shift 2 ;;
    --runs)     RUNS="$2"; shift 2 ;;
    --cpus)     CPUS="$2"; shift 2 ;;
    --mem-mb)   MEM_MB="$2"; shift 2 ;;
    --sha)      REPO_SHA="$2"; shift 2 ;;
    --out)      OUT_FILE="$2"; shift 2 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

ARCH="$(uname -m)"
HOST_KERNEL="$(uname -r)"
HOST_LOAD="$(awk '{print $1}' /proc/loadavg 2>/dev/null || echo 0.00)"
TS="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

now_ns() { date +%s%N; }

TMP_SAMPLES="$(mktemp)"
trap 'rm -f "$TMP_SAMPLES"' EXIT

case "$TRACK" in
  s1|S1)
    ARM="${ARM:-os1}"
    command -v "$VM_BIN" >/dev/null 2>&1 || { echo "missing vm binary: $VM_BIN" >&2; exit 1; }
    i=1
    while [ "$i" -le "$RUNS" ]; do
      t0="$(now_ns)"
      "$VM_BIN" run --cpus "$CPUS" --memory "$MEM_MB" -- /bin/true >/dev/null 2>&1
      t1="$(now_ns)"
      awk -v a="$t0" -v b="$t1" 'BEGIN { printf "%.2f\n", (b - a) / 1000000.0 }' >> "$TMP_SAMPLES"
      i=$((i + 1))
    done
    TRACK_ID="S1_cold_boot_exec_exit"
    ;;
  s4|S4)
    ARM="${ARM:-browser1_blink}"
    [ -n "$URL" ] || { echo "s4 requires --url <fixture-url>" >&2; exit 2; }
    command -v "$BROWSER_BIN" >/dev/null 2>&1 || { echo "missing browser binary: $BROWSER_BIN" >&2; exit 1; }
    case "$ARM" in
      browser1_blink)    ENGINE="chrome" ;;
      browser1_firefox)  ENGINE="firefox" ;;
      browser2_ladybird) ENGINE="ladybird" ;;
      *) echo "unsupported s4 arm: $ARM" >&2; exit 2 ;;
    esac
    i=1
    while [ "$i" -le "$RUNS" ]; do
      SESSION="seijaku-${ARM}-${i}-$$"
      t0="$(now_ns)"
      "$BROWSER_BIN" --session "$SESSION" --engine "$ENGINE" open "$URL" >/dev/null 2>&1
      "$BROWSER_BIN" --session "$SESSION" snapshot >/dev/null 2>&1
      "$BROWSER_BIN" --session "$SESSION" close >/dev/null 2>&1 || true
      t1="$(now_ns)"
      awk -v a="$t0" -v b="$t1" 'BEGIN { printf "%.2f\n", (b - a) / 1000000.0 }' >> "$TMP_SAMPLES"
      i=$((i + 1))
    done
    TRACK_ID="S4_headless_agentic_browser"
    ;;
  *)
    echo "unsupported track: $TRACK (expected s1 or s4)" >&2
    exit 2
    ;;
esac

STATS="$(sort -n "$TMP_SAMPLES" | awk '
  { a[NR] = $1; sum += $1 }
  END {
    n = NR;
    min = a[1];
    max = a[n];
    mean = sum / n;
    if (n % 2 == 1) med = a[(n + 1) / 2];
    else med = (a[n / 2] + a[n / 2 + 1]) / 2.0;
    p95_idx = int(0.95 * n);
    if (p95_idx < 1) p95_idx = 1;
    if (p95_idx > n) p95_idx = n;
    p95 = a[p95_idx];
    printf "%.2f %.2f %.2f %.2f %.2f\n", min, med, mean, p95, max;
  }')"

read -r MIN_MS MEDIAN_MS MEAN_MS P95_MS MAX_MS <<EOF
$STATS
EOF

SAMPLES_JSON="$(awk 'BEGIN{printf "["} NR>1{printf ","} {printf "%s",$1} END{printf "]"}' "$TMP_SAMPLES")"

BODY="$(cat <<EOF
{"schema":"hanzo.seijaku.bench_receipt.v1","hip":"HIP-1656","timestamp":"${TS}","track":"${TRACK_ID}","arm":"${ARM}","repo_sha":"${REPO_SHA}","arch":"${ARCH}","host_kernel":"${HOST_KERNEL}","cpus":${CPUS},"memory_mb":${MEM_MB},"host_load_1m":${HOST_LOAD},"n":${RUNS},"samples_ms":${SAMPLES_JSON},"min_ms":${MIN_MS},"median_ms":${MEDIAN_MS},"mean_ms":${MEAN_MS},"p95_ms":${P95_MS},"max_ms":${MAX_MS}}
EOF
)"

SHA="$(printf '%s' "$BODY" | sha256sum | awk '{print $1}')"
RECEIPT="${BODY%\}},\"receipt_sha256\":\"${SHA}\"}"

if [ -n "$OUT_FILE" ]; then
  mkdir -p "$(dirname "$OUT_FILE")"
  printf '%s\n' "$RECEIPT" > "$OUT_FILE"
fi
printf '%s\n' "$RECEIPT"
