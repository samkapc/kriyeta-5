# 06 - Testing and Offline Simulation

- Simulate IoT payload (bulb sample) and verify cleaned output removes sensitive keys.
- Test offline mode: if external target unreachable, directly control simulated device and still log.
- Provide simple CLI or script to send test payloads; verify stats and logs.
- Measure performance on constrained device; avoid multi-thread complexity.
