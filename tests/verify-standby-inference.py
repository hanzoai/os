#!/usr/bin/env python3
"""Regression test against an isolated guest's standby bridge (no engine configured).

Run inside a disposable VM: python3 tests/verify-standby-inference.py
This test makes no external requests and must not target a production runtime.
"""
import json
import urllib.error
import urllib.request

base = "http://127.0.0.1:3690"
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
with opener.open(base + "/v1/ai/status", timeout=5) as response:
    status = json.load(response)
assert status["mode"] == "bridge", status
assert status["active_model"] is None, status
assert status["inference_configured"] is False, status
assert status["inference_ready"] is False, status

request = urllib.request.Request(
    base + "/v1/chat/completions",
    data=json.dumps({"model": "nonexistent-local-test-model", "messages": [
        {"role": "user", "content": "Reply with 42."}
    ]}).encode(),
    headers={"Content-Type": "application/json"},
    method="POST",
)
try:
    with opener.open(request, timeout=5) as response:
        raise AssertionError(f"Standby bridge returned unexpected success: {response.status}")
except urllib.error.HTTPError as exc:
    assert exc.code == 503, exc.code
    body = json.load(exc)
    assert body["error"]["code"] == "local_inference_unavailable", body
    assert "choices" not in body, body

print("PASS: standby health is separate from inference; no synthetic completion.")
