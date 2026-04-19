# Telemetry Scrubber Proxy

Minimal C++17 proxy for IoT telemetry privacy filtering, local logging, and offline fallback behavior.

## Features

- Accepts telemetry on `POST /proxy`.
- Accepts device commands on `POST /device/control`.
- Supports runtime filter toggle via `POST /proxy/filter` and `GET /proxy/filter`.
- Supports manual offline bulb status via `POST /bulb/force` and `GET /bulb/force`.
- Logs original payload, cleaned payload, and removed keys to local files.
- Forwards payload to upstream cloud `/ingest`; falls back to local response when upstream is unreachable.

## Ubuntu Prerequisites

This project uses CMake FetchContent, so third-party C++ libraries are downloaded during configure.

Install required packages:

```bash
sudo apt update
sudo apt install -y build-essential cmake git ninja-build ca-certificates curl jq
```

### Required

- `g++` with C++17 support
- `cmake` >= 3.16
- `git` (needed for dependency download)
- Internet access on first configure/build

### Runtime

- Port `3002` must be available
- Write permission for `data/` directory

## Build

From project root:

```bash
cmake -S . -B build -G Ninja
cmake --build build -j
```

If you want to use Makefiles instead of Ninja:

```bash
cmake -S . -B build
cmake --build build -j"$(nproc)"
```

## Run

```bash
./build/proxy
```

Server starts on:

- `0.0.0.0:3002`

## Configuration

- `LATENCY_MS` (optional): adds artificial delay before forwarding.

Example:

```bash
LATENCY_MS=250 ./build/proxy
```

### Hardcoded Upstream

Current upstream target is:

- Host: `172.16.48.184`
- Port: `3005`
- Path: `/ingest`

If you need another target, update the client creation in `src/main.cpp`.

## Data Files

At runtime, the app creates:

- `data/logs.jsonl`
- `data/logs.stats.json`

Current code keeps only the latest `kMaxStoredLogs` entry in `logs.jsonl` (currently set to `1`).

## API

### Health

- `GET /status`

Example:

```bash
curl -s http://172.16.48.184:3002/status | jq
```

### Filter Mode

- `POST /proxy/filter`
- `GET /proxy/filter`

Accepted body forms include:

- `{"mode":"on"}`
- `{"mode":"off"}`
- `{"enabled":true}`
- `{"enabled":false}`

Examples:

```bash
curl -s -X POST http://172.16.48.184:3002/proxy/filter \
  -H "Content-Type: application/json" \
  -d '{"mode":"on"}' | jq

curl -s http://172.16.48.184:3002/proxy/filter | jq
```

### Proxy Telemetry

- `POST /proxy`

Example:

```bash
curl -s -X POST http://172.16.48.184:3002/proxy \
  -H "Content-Type: application/json" \
  -d '{"deviceId":"bulb-01","status":"on","location":"home"}' | jq
```

### Device Control

- `POST /device/control`

If input has `status: "on"|"off"`, proxy derives `command: "turn_on"|"turn_off"` for upstream payload.

Example:

```bash
curl -s -X POST http://172.16.48.184:3002/device/control \
  -H "Content-Type: application/json" \
  -d '{"deviceId":"bulb-01","status":"off"}' | jq
```

### Manual Offline Bulb State

- `POST /bulb/force`
- `GET /bulb/force`

Examples:

```bash
curl -s -X POST http://172.16.48.184:3002/bulb/force \
  -H "Content-Type: application/json" \
  -d '{"status":"on"}' | jq

curl -s http://172.16.48.184:3002/bulb/force | jq
```

### Logs and Stats

- `GET /logs?limit=1`
- `GET /stats`

Examples:

```bash
curl -s "http://172.16.48.184:3002/logs?limit=1" | jq
curl -s http://172.16.48.184:3002/stats | jq
```

## Offline Fallback Behavior

When upstream cloud is unreachable:

- `POST /proxy` and `POST /device/control` return:

```json
{ "status": "on" }
```

or

```json
{ "status": "off" }
```

Based on current manual state from `/bulb/force`.

## Project Structure

- `src/main.cpp` - HTTP server and route wiring
- `src/privacy_engine.*` - key filtering logic
- `src/log_store.*` - JSONL logging and stats persistence
- `docs/` - design notes
