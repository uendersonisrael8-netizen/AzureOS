#!/usr/bin/env python3
"""Validate AzureOS package lists against the Debian bookworm archive.

This tool is intentionally dependency-free (urllib + lzma). It downloads the
binary package indexes once, caches them, and reports any unknown package name.
Useful before pushing a change that would otherwise fail in the ISO build.
"""
from __future__ import annotations

import lzma
import sys
import tempfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CACHE = Path(tempfile.gettempdir()) / "azureos-apt-index"
MIRROR = "https://deb.debian.org/debian/dists/bookworm"
COMPONENTS = ("main", "contrib", "non-free", "non-free-firmware")
ARCHES = ("amd64", "i386")


def index_path(component: str, arch: str) -> Path:
    return CACHE / f"{component}-{arch}.packages"


def download(component: str, arch: str) -> set[str]:
    target = index_path(component, arch)
    if not target.exists() or target.stat().st_size < 1024:
        CACHE.mkdir(parents=True, exist_ok=True)
        url = f"{MIRROR}/{component}/binary-{arch}/Packages.xz"
        print(f"  fetching {component}/{arch} ...", flush=True)
        req = urllib.request.Request(url, headers={"User-Agent": "AzureOS-validate/1.0"})
        with urllib.request.urlopen(req, timeout=180) as response:
            raw = response.read()
        try:
            data = lzma.decompress(raw).decode("utf-8", "replace")
        except lzma.LZMAError:
            # non-free-firmware may have an uncompressed index in some mirrors
            data = raw.decode("utf-8", "replace")
        target.write_text(data, encoding="utf-8")
    names = set()
    for line in target.read_text(encoding="utf-8", errors="replace").splitlines():
        if line.startswith("Package: "):
            names.add(line[9:].strip())
    return names


def read_list(path: Path) -> list[str]:
    packages = []
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.split("#", 1)[0].strip()
        if line:
            packages.append(line)
    return packages


def main() -> int:
    cache: dict[tuple[str, str], set[str]] = {}

    def available(name: str) -> bool:
        base, _, arch = name.partition(":")
        arch = arch or "amd64"
        for component in COMPONENTS:
            key = (component, arch)
            if key not in cache:
                try:
                    cache[key] = download(component, arch)
                except Exception as exc:  # network issues should be visible
                    print(f"  ! could not read {component}/{arch}: {exc}")
                    cache[key] = set()
            if base in cache[key]:
                return True
        return False

    failures = 0
    for list_name in ("packages-base.list", "packages-live.list", "packages-build.list"):
        path = ROOT / "config" / list_name
        packages = read_list(path)
        print(f"\n{list_name}: {len(packages)} packages")
        missing = [pkg for pkg in packages if not available(pkg)]
        if missing:
            failures += len(missing)
            for pkg in missing:
                print(f"  MISSING: {pkg}")
        else:
            print("  all names found in bookworm")
    print(f"\n{'OK' if failures == 0 else str(failures) + ' missing package(s)'}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
