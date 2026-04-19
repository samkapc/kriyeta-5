from __future__ import annotations

import json
import os
from datetime import datetime, timezone
from threading import Lock
from time import sleep
from typing import Any, Dict, Tuple

import requests
from flask import Flask, Response, jsonify, request

from log_store import LogEntry, LogStore
from privacy_engine import PrivacyEngine, PrivacyResult


def parse_on_off_string(value: str) -> Tuple[bool, bool]:
    lower = value.lower()
    if lower in ("on", "true", "1"):
        return True, True
    if lower in ("off", "false", "0"):
        return True, False
    return False, False


def _parse_toggle_value(value: Any) -> Tuple[bool, bool]:
    if isinstance(value, bool):
        return True, value

    if isinstance(value, str):
        return parse_on_off_string(value)

    if isinstance(value, int) and not isinstance(value, bool):
        if value in (0, 1):
            return True, value == 1

    return False, False


def parse_filter_toggle(input_payload: Any) -> Tuple[bool, bool]:
    if isinstance(input_payload, (bool, str, int)) and not isinstance(input_payload, bool):
        return _parse_toggle_value(input_payload)

    if isinstance(input_payload, bool):
        return True, input_payload

    if not isinstance(input_payload, dict):
        return False, False

    for key in ("enabled", "status", "mode"):
        if key in input_payload:
            ok, enabled = _parse_toggle_value(input_payload[key])
            if ok:
                return True, enabled

    return False, False


def parse_bulb_status(input_payload: Any) -> Tuple[bool, bool]:
    if isinstance(input_payload, (bool, str, int)) and not isinstance(input_payload, bool):
        return _parse_toggle_value(input_payload)

    if isinstance(input_payload, bool):
        return True, input_payload

    if not isinstance(input_payload, dict):
        return False, False

    for key in ("status", "mode"):
        if key in input_payload:
            ok, is_on = _parse_toggle_value(input_payload[key])
            if ok:
                return True, is_on

    return False, False


def read_latency_ms() -> int:
    env_val = os.getenv("LATENCY_MS")
    if env_val is None:
        return 0

    try:
        return max(0, int(env_val))
    except Exception:
        return 0


def now_iso8601() -> str:
    now = datetime.now(timezone.utc)
    return now.strftime("%Y-%m-%dT%H:%M:%S.") + f"{now.microsecond // 1000:03d}Z"


def simulate_device(payload: Dict[str, Any]) -> Dict[str, Any]:
    return {
        "mode": "offline",
        "ack": payload.get("command", "noop"),
        "deviceId": payload.get("deviceId", "unknown"),
    }


def derive_command(input_payload: Any) -> str:
    if not isinstance(input_payload, dict):
        return ""

    status = input_payload.get("status")
    if not isinstance(status, str):
        return ""

    lower = status.lower()
    if lower == "on":
        return "turn_on"
    if lower == "off":
        return "turn_off"
    return ""


def parse_request_json() -> Tuple[bool, Any]:
    body = request.get_data(cache=False, as_text=True)
    try:
        return True, json.loads(body)
    except Exception:
        return False, None


latency_ms = read_latency_ms()

state_lock = Lock()
cloud_online = True
filtering_enabled = False
manual_bulb_on = False

log_store = LogStore("data/logs.jsonl")
engine = PrivacyEngine()

app = Flask(__name__)


@app.after_request
def set_default_headers(response: Response) -> Response:
    response.headers["Access-Control-Allow-Origin"] = "*"
    response.headers["Access-Control-Allow-Headers"] = "*"
    response.headers["Access-Control-Allow-Methods"] = "GET, POST, OPTIONS"
    return response


def options_no_content() -> Response:
    return Response(status=204)


app.add_url_rule("/proxy", "options_proxy", options_no_content, methods=["OPTIONS"])
app.add_url_rule("/device/control", "options_device_control", options_no_content, methods=["OPTIONS"])
app.add_url_rule("/proxy/filter", "options_proxy_filter", options_no_content, methods=["OPTIONS"])
app.add_url_rule("/bulb/force", "options_bulb_force", options_no_content, methods=["OPTIONS"])
app.add_url_rule("/logs", "options_logs", options_no_content, methods=["OPTIONS"])
app.add_url_rule("/stats", "options_stats", options_no_content, methods=["OPTIONS"])
app.add_url_rule("/status", "options_status", options_no_content, methods=["OPTIONS"])


def process_payload(is_device_control: bool) -> Response:
    global cloud_online

    ok, input_payload = parse_request_json()
    if not ok:
        return jsonify({"error": "invalid json"}), 400

    with state_lock:
        current_filtering_enabled = filtering_enabled

    if current_filtering_enabled:
        result = engine.process(input_payload)
    else:
        result = PrivacyResult(cleaned_payload=input_payload)

    if is_device_control:
        cmd = derive_command(input_payload)
        if cmd and isinstance(result.cleaned_payload, dict):
            result.cleaned_payload["command"] = cmd

    entry = LogEntry(
        timestamp=now_iso8601(),
        original_payload=input_payload,
        cleaned_payload=result.cleaned_payload,
        removed_keys=result.removed_keys,
    )
    log_store.append(entry)

    if latency_ms > 0:
        sleep(latency_ms / 1000.0)

    try:
        upstream_res = requests.post(
            "http://127.0.0.1:3005/ingest",
            json=result.cleaned_payload,
            timeout=(2, 5),
        )

        with state_lock:
            cloud_online = 200 <= upstream_res.status_code < 300

        content_type = upstream_res.headers.get("Content-Type", "application/json")
        return Response(
            response=upstream_res.content,
            status=upstream_res.status_code,
            content_type=content_type,
        )
    except requests.RequestException:
        with state_lock:
            cloud_online = False
            fallback_status = "on" if manual_bulb_on else "off"
        return jsonify({"status": fallback_status}), 200


@app.post("/proxy")
def post_proxy() -> Response:
    return process_payload(False)


@app.post("/device/control")
def post_device_control() -> Response:
    return process_payload(True)


@app.post("/proxy/filter")
def post_proxy_filter() -> Response:
    global filtering_enabled

    ok, input_payload = parse_request_json()
    if not ok:
        return jsonify({"error": "invalid json"}), 400

    parsed, enabled = parse_filter_toggle(input_payload)
    if not parsed:
        return jsonify({"error": "expected mode/enabled/status as on|off, true|false, or 1|0"}), 400

    with state_lock:
        filtering_enabled = enabled

    return jsonify({"mode": "on" if enabled else "off"}), 200


@app.get("/proxy/filter")
def get_proxy_filter() -> Response:
    with state_lock:
        enabled = filtering_enabled
    return jsonify({"mode": "on" if enabled else "off"}), 200


@app.post("/bulb/force")
def post_bulb_force() -> Response:
    global manual_bulb_on

    ok, input_payload = parse_request_json()
    if not ok:
        return jsonify({"error": "invalid json"}), 400

    parsed, is_on = parse_bulb_status(input_payload)
    if not parsed:
        return jsonify({"error": "expected status/mode as on|off, true|false, or 1|0"}), 400

    with state_lock:
        manual_bulb_on = is_on

    return jsonify({"status": "on" if is_on else "off"}), 200


@app.get("/bulb/force")
def get_bulb_force() -> Response:
    with state_lock:
        is_on = manual_bulb_on
    return jsonify({"status": "on" if is_on else "off"}), 200


@app.get("/logs")
def get_logs() -> Response:
    limit = LogStore.kMaxStoredLogs
    if "limit" in request.args:
        try:
            limit = int(request.args["limit"])
            limit = max(1, min(limit, LogStore.kMaxStoredLogs))
        except Exception:
            pass

    rows = log_store.read_recent(limit)
    return jsonify(rows), 200


@app.get("/stats")
def get_stats() -> Response:
    with state_lock:
        online = cloud_online

    out = log_store.stats()
    out["status"] = online
    return jsonify(out), 200


@app.get("/status")
def get_status() -> Response:
    with state_lock:
        mode = "on" if filtering_enabled else "off"

    return jsonify({"status": "ok", "mode": mode}), 200


if __name__ == "__main__":
    bind_host = "0.0.0.0"
    port = 3002
    print(f"Proxy listening on {bind_host}:{port}")
    app.run(host=bind_host, port=port, threaded=True)
