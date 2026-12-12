#!/usr/bin/env python3
"""Bump the AzureOS version in version.json.

Examples:
    python3 tools/bump_version.py patch
    python3 tools/bump_version.py minor --notes "Novo tema de verão."
    python3 tools/bump_version.py 1.2.0 --date 2026-12-31
    python3 tools/bump_version.py patch --sha256 <hex>

The new version is printed on stdout; diagnostics go to stderr, so the script
can be used by publish-update.sh without parsing extra text.
"""
from __future__ import annotations

import argparse
import datetime as _dt
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VERSION_FILE = ROOT / "version.json"
SEMVER = re.compile(r"^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Atualiza a versão do AzureOS")
    parser.add_argument(
        "target",
        help="patch, minor, major ou uma versão completa no formato X.Y.Z",
    )
    parser.add_argument("--notes", action="append", default=[],
                        help="nota de changelog (pode ser repetida)")
    parser.add_argument("--date", help="data de lançamento AAAA-MM-DD (padrão: hoje)")
    parser.add_argument("--sha256", help="SHA-256 do ISO desta versão")
    parser.add_argument("--keep-changelog", action="store_true",
                        help="não substitui o changelog pelas notas informadas")
    parser.add_argument("--dry-run", action="store_true",
                        help="mostra a nova versão sem gravar o arquivo")
    return parser.parse_args()


def fail(message: str) -> None:
    print(f"bump_version: {message}", file=sys.stderr)
    raise SystemExit(2)


def next_version(current: str, target: str) -> str:
    if target in ("patch", "minor", "major"):
        match = SEMVER.match(current)
        if not match:
            fail(f"versão atual inválida em version.json: {current!r}")
        major, minor, patch = (int(part) for part in match.groups())
        if target == "major":
            return f"{major + 1}.0.0"
        if target == "minor":
            return f"{major}.{minor + 1}.0"
        return f"{major}.{minor}.{patch + 1}"
    if not SEMVER.match(target):
        fail(f"versão inválida: {target!r} (use patch, minor, major ou X.Y.Z)")
    return target


def main() -> int:
    args = parse_args()
    try:
        data = json.loads(VERSION_FILE.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        fail(f"não foi possível ler {VERSION_FILE}: {exc}")

    current = str(data.get("version") or "0.0.0")
    version = next_version(current, args.target)
    release_date = args.date or _dt.date.today().isoformat()
    try:
        _dt.date.fromisoformat(release_date)
    except ValueError:
        fail(f"data inválida: {release_date!r} (use AAAA-MM-DD)")

    data["version"] = version
    data["release_date"] = release_date
    if args.sha256:
        sha = args.sha256.strip().lower()
        if not re.fullmatch(r"[0-9a-f]{64}", sha):
            fail("--sha256 precisa ter 64 caracteres hexadecimais")
        data["sha256"] = sha
    if args.notes and not args.keep_changelog:
        data["changelog"] = [
            note.replace("{version}", version) for note in args.notes
        ]

    if not args.dry_run:
        VERSION_FILE.write_text(
            json.dumps(data, ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )
    print(version)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
