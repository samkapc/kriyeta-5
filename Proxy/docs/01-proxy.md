# 01 - Proxy Server Module

- Implement /proxy POST handler using cpp-httplib (header-only) in C++.
- Parse JSON body, call privacy engine, produce cleaned payload; optional small latency simulation.
- Forward cleaned payload to target or echo simulated response; ensure offline path to local device simulator.
- Log original and cleaned payloads plus removed keys/score via database module.
- Keep single-threaded event loop; avoid heavy dependencies.
