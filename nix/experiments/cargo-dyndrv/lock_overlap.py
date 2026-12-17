#!/usr/bin/env python3
"""Predict per-crate cache reuse between consecutive `wrappers` versions.

For each version in nix/ext/versions.json, fetch Cargo.lock from the upstream
tag, then report how many third-party crates (name, version, source) are shared
with the previous version. A per-crate cache only hits when rustc also matches,
so the "usable" column is zero whenever the rust pin changed.

Needs network and `gh`. No Nix involved.
"""
import base64
import json
import subprocess
import sys
import tomllib
from pathlib import Path

VERSIONS = Path(__file__).resolve().parents[2] / "ext" / "versions.json"
REPO = "supabase/wrappers"


def fetch_lock(version: str) -> set[tuple[str, str, str]] | None:
    cmd = ["gh", "api", f"repos/{REPO}/contents/Cargo.lock?ref=v{version}", "--jq", ".content"]
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode != 0:
        return None
    data = tomllib.loads(base64.b64decode(res.stdout).decode())
    # packages without a source are workspace members: always rebuilt
    return {(p["name"], p["version"], p["source"]) for p in data["package"] if "source" in p}


def vkey(v: str) -> tuple[int, ...]:
    return tuple(int(x) for x in v.split("."))


def main() -> int:
    entries = json.loads(VERSIONS.read_text())["wrappers"]
    print(f"{'version':8} {'rust':8} {'pgrx':8} {'crates':>6} {'shared':>6} {'share%':>6} {'usable%':>7}")
    prev = None
    for ver in sorted(entries, key=vkey):
        meta = entries[ver]
        lock = fetch_lock(ver)
        if lock is None:
            print(f"{ver:8} {meta['rust']:8} {meta['pgrx']:8} {'no Cargo.lock at tag':>30}")
            prev = None
            continue
        if prev is not None:
            shared = len(lock & prev[1])
            share = 100 * shared / len(lock)
            usable = share if prev[0]["rust"] == meta["rust"] else 0.0
            print(f"{ver:8} {meta['rust']:8} {meta['pgrx']:8} {len(lock):6} {shared:6} {share:6.1f} {usable:7.1f}")
        else:
            print(f"{ver:8} {meta['rust']:8} {meta['pgrx']:8} {len(lock):6} {'-':>6} {'-':>6} {'-':>7}")
        prev = (meta, lock)
    return 0


if __name__ == "__main__":
    sys.exit(main())
