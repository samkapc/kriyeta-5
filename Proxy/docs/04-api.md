# 04 - Backend API

- Expose GET /logs, GET /stats, POST /device/control, GET /status.
- Expose POST /proxy/filter to turn filtering ON/OFF at runtime.
- Expose GET /proxy/filter to read current filtering mode.
- Expose POST /bulb/force to set manual bulb status (on/off).
- Expose GET /bulb/force to read manual bulb status.
- POST /proxy and POST /device/control relay the cloud /ingest response body/status.
- If cloud is unreachable, /proxy and /device/control return manual fallback: `{ "status": "on" | "off" }`.
- Wire endpoints to proxy + database + offline device simulator.
- Keep C++ HTTP server minimal and single-threaded.
- Validate inputs; return JSON responses for API clients.

## Filter Toggle

`POST /proxy/filter`

- Request body supports any of:
- `{ "mode": "on" }`
- `{ "mode": "off" }`
- `{ "enabled": true }`
- `{ "enabled": false }`
- `{ "status": "on" }`
- `{ "status": "off" }`

When filtering is `on`, behavior stays the same as before (privacy scrubber runs).
When filtering is `off`, payload is forwarded without filtering.

`GET /proxy/filter`

- Returns current mode as JSON:
- `{ "mode": "on" }`

## Bulb Force

`POST /bulb/force`

- Request body supports any of:
- `{ "status": "on" }`
- `{ "status": "off" }`
- `{ "mode": "on" }`
- `{ "mode": "off" }`

- Response:
- `{ "status": "on" }`

`GET /bulb/force`

- Returns current manual fallback status:
- `{ "status": "off" }`
