from __future__ import annotations

import argparse
import subprocess
import sys
import zipfile
from datetime import datetime
from pathlib import Path


def run_git(repo_root: Path, *args: str) -> str:
    result = subprocess.run(
        ["git", "-C", str(repo_root), *args],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    if result.returncode != 0:
        raise RuntimeError(result.stderr.strip() or "Git command failed")
    return result.stdout


def find_repo_root(start_path: Path) -> Path:
    output = run_git(start_path, "rev-parse", "--show-toplevel")
    return Path(output.strip())


def list_files_to_zip(repo_root: Path) -> list[Path]:
    output = run_git(repo_root, "ls-files", "-z", "--cached", "--others", "--exclude-standard")
    relative_files = [p for p in output.split("\0") if p]
    result: list[Path] = []
    for rel in relative_files:
        rel_path = Path(rel)
        abs_path = repo_root / rel_path
        if abs_path.is_file():
            result.append(rel_path)
    return result


def default_output_path(repo_root: Path) -> Path:
    timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    return repo_root.parent / f"{repo_root.name}_{timestamp}.zip"


def create_zip(repo_root: Path, output_zip: Path) -> int:
    files = list_files_to_zip(repo_root)
    output_zip = output_zip.resolve()
    output_zip.parent.mkdir(parents=True, exist_ok=True)

    if output_zip.exists():
        output_zip.unlink()

    added = 0
    with zipfile.ZipFile(output_zip, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for rel_path in files:
            abs_path = (repo_root / rel_path).resolve()
            if abs_path == output_zip:
                continue
            archive.write(abs_path, rel_path.as_posix())
            added += 1

    return added


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Create a zip archive from a Git repository, excluding ignored files."
    )
    parser.add_argument(
        "--repo",
        default=".",
        help="Path inside the Git repository (default: current directory).",
    )
    parser.add_argument(
        "--output",
        default=None,
        help="Output zip path (default: ../<repo_name>_<timestamp>.zip).",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    start_path = Path(args.repo).resolve()

    try:
        repo_root = find_repo_root(start_path)
    except RuntimeError as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1

    output_zip = Path(args.output).resolve() if args.output else default_output_path(repo_root)

    try:
        added = create_zip(repo_root, output_zip)
    except Exception as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1

    print(f"Created zip: {output_zip}")
    print(f"Files added: {added}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())