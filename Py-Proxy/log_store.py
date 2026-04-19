from __future__ import annotations

from collections import deque
from dataclasses import dataclass
from pathlib import Path
from threading import Lock
from typing import Any, Deque, Dict, List
import json


@dataclass
class LogEntry:
    timestamp: str
    original_payload: Any
    cleaned_payload: Any
    removed_keys: List[str]


class LogStore:
    kMaxStoredLogs = 1

    def __init__(self, path: str) -> None:
        self.path = Path(path)
        self.stats_path = self._build_stats_path(self.path)
        self.recent_rows: Deque[Dict[str, Any]] = deque()
        self.total_requests = 0
        self.total_blocked_keys = 0
        self._lock = Lock()

        self.path.parent.mkdir(parents=True, exist_ok=True)
        self.load_from_disk()

    @staticmethod
    def _build_stats_path(log_path: Path) -> Path:
        return log_path.parent / f"{log_path.stem}.stats.json"

    @staticmethod
    def _removed_key_count(row: Any) -> int:
        if isinstance(row, dict):
            removed_keys = row.get("removed_keys")
            if isinstance(removed_keys, list):
                return len(removed_keys)
        return 0

    def load_from_disk(self) -> None:
        loaded_stats = False

        if self.stats_path.exists():
            try:
                with self.stats_path.open("r", encoding="utf-8") as stats_in:
                    parsed = json.load(stats_in)
                    has_total_requests = isinstance(parsed.get("total_requests"), int) and parsed["total_requests"] >= 0
                    has_total_blocked_keys = isinstance(parsed.get("total_blocked_keys"), int) and parsed[
                        "total_blocked_keys"
                    ] >= 0

                    if has_total_requests and has_total_blocked_keys:
                        self.total_requests = parsed["total_requests"]
                        self.total_blocked_keys = parsed["total_blocked_keys"]
                        loaded_stats = True
            except Exception:
                pass

        if self.path.exists():
            with self.path.open("r", encoding="utf-8") as in_file:
                for line in in_file:
                    line = line.strip()
                    if not line:
                        continue

                    try:
                        row = json.loads(line)
                        self.recent_rows.append(row)
                        while len(self.recent_rows) > self.kMaxStoredLogs:
                            self.recent_rows.popleft()

                        if not loaded_stats:
                            self.total_requests += 1
                            self.total_blocked_keys += self._removed_key_count(row)
                    except Exception:
                        pass

        self.flush_logs_to_disk()
        self.flush_stats_to_disk()

    def flush_logs_to_disk(self) -> None:
        with self.path.open("w", encoding="utf-8") as out:
            for row in self.recent_rows:
                out.write(json.dumps(row, separators=(",", ":")))
                out.write("\n")

    def flush_stats_to_disk(self) -> None:
        stats_row = {
            "total_requests": self.total_requests,
            "total_blocked_keys": self.total_blocked_keys,
        }

        with self.stats_path.open("w", encoding="utf-8") as out:
            out.write(json.dumps(stats_row, separators=(",", ":")))
            out.write("\n")

    def append(self, entry: LogEntry) -> None:
        row = {
            "timestamp": entry.timestamp,
            "original_payload": entry.original_payload,
            "cleaned_payload": entry.cleaned_payload,
            "removed_keys": entry.removed_keys,
        }

        with self._lock:
            self.recent_rows.append(row)
            while len(self.recent_rows) > self.kMaxStoredLogs:
                self.recent_rows.popleft()

            self.total_requests += 1
            self.total_blocked_keys += len(entry.removed_keys)

            self.flush_logs_to_disk()
            self.flush_stats_to_disk()

    def read_recent(self, limit: int) -> List[Dict[str, Any]]:
        with self._lock:
            if limit == 0 or not self.recent_rows:
                return []

            requested = min(limit, self.kMaxStoredLogs)
            count = min(requested, len(self.recent_rows))

            rows: List[Dict[str, Any]] = []
            reverse_rows = list(reversed(self.recent_rows))
            for idx in range(count):
                rows.append(reverse_rows[idx])
            return rows

    def stats(self) -> Dict[str, int]:
        with self._lock:
            return {
                "total_requests": self.total_requests,
                "total_blocked_keys": self.total_blocked_keys,
            }
