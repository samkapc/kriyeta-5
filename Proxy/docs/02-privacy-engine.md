# 02 - Privacy Engine Module

- Implement rule-based getAllowedKeys(json) returning allowed keys list.
- Maintain allowed_keys and blocked_keys; focus only on removing sensitive fields (no scoring).
- Return {allowed_keys, removed_keys}; design interface to swap to ONNX model later.
- Support configurable policy with minimal allocations; keep module standalone.
