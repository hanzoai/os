#!/usr/bin/env bash
# verify-standby-inference.sh — Regression test against an isolated guest's standby bridge
# (no inference engine configured).
#
# Run inside a disposable VM: bash tests/verify-standby-inference.sh
# This test makes no external requests and must not target a production runtime.
# License: MIT OR Apache-2.0
set -euo pipefail

BASE="http://127.0.0.1:3690"

STATUS_JSON="$(curl -fsS --noproxy '*' --max-time 5 "${BASE}/v1/ai/status")"
printf '%s' "$STATUS_JSON" | jq -e '
  .mode == "bridge"
  and .active_model == null
  and .inference_configured == false
  and .inference_ready == false
' >/dev/null || {
  echo "FAIL: unexpected /v1/ai/status payload: ${STATUS_JSON}" >&2
  exit 1
}

RESP_BODY="$(mktemp)"
trap 'rm -f "$RESP_BODY"' EXIT

HTTP_CODE="$(curl -sS --noproxy '*' --max-time 5 \
  -o "$RESP_BODY" \
  -w '%{http_code}' \
  -H 'Content-Type: application/json' \
  -X POST \
  -d '{"model":"nonexistent-local-test-model","messages":[{"role":"user","content":"Reply with 42."}]}' \
  "${BASE}/v1/chat/completions")"

if [[ "$HTTP_CODE" != "503" ]]; then
  echo "FAIL: expected HTTP 503 from standby bridge, got ${HTTP_CODE}: $(cat "$RESP_BODY")" >&2
  exit 1
fi

jq -e '
  .error.code == "local_inference_unavailable"
  and (has("choices") | not)
' "$RESP_BODY" >/dev/null || {
  echo "FAIL: unexpected error body from standby bridge: $(cat "$RESP_BODY")" >&2
  exit 1
}

echo "PASS: standby health is separate from inference; no synthetic completion."
