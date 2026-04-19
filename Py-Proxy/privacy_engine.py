from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any, List, Optional, Set


@dataclass
class PrivacyResult:
    cleaned_payload: Any = field(default_factory=dict)
    allowed_keys: List[str] = field(default_factory=list)
    removed_keys: List[str] = field(default_factory=list)


@dataclass
class Policy:
    allowed_keys: List[str]
    blocked_keys: List[str]


class PrivacyEngine:
    def __init__(self, policy: Optional[Policy] = None) -> None:
        self.policy = policy or self.default_policy()
        self.allowed_set: Set[str] = set(self.policy.allowed_keys)
        self.blocked_set: Set[str] = set(self.policy.blocked_keys)

    @staticmethod
    def default_policy() -> Policy:
        return Policy(
            allowed_keys=["deviceId", "command", "status"],
            blocked_keys=["location", "usage_pattern", "analytics", "timestamp"],
        )

    def process(self, input_payload: Any) -> PrivacyResult:
        result = PrivacyResult()

        if not isinstance(input_payload, dict):
            return result

        for key, value in input_payload.items():
            if key in self.allowed_set:
                result.allowed_keys.append(key)
                result.cleaned_payload[key] = value
            else:
                result.removed_keys.append(key)

        return result
