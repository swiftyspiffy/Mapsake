#!/usr/bin/env python3
"""Exercise real delayed cleanup in the disposable Release-launch simulator only."""
import json
from pathlib import Path
import os
import subprocess
import sys
import time
import uuid


def simctl(*args):
    return subprocess.check_output(["xcrun", "simctl", *args], text=True).strip()


def main():
    device = sys.argv[1]
    devices = json.loads(simctl("list", "devices", "--json"))["devices"]
    matches = [d for group in devices.values() for d in group if d["udid"] == device]
    if len(matches) != 1 or not matches[0]["name"].startswith("Mapsake Release Launch "):
        raise RuntimeError("Only the Release lane's disposable simulator may be seeded")
    container = Path(simctl("get_app_container", device, "org.example.Mapsake", "data"))
    if not container.is_dir():
        raise RuntimeError("Missing disposable app container")
    temporary = container / "tmp"
    token = str(uuid.uuid4())
    old = temporary / f"sharedmap-{token}.json"
    protected = [
        temporary / f"mapsake-raw-data-{token}.zip",
        temporary / f"sharedmap-{uuid.uuid4()}.json",
        container / "Documents" / f"storage-preservation-{token}.json",
    ]
    payload = b"release integration fixture: keep original manual history and export bytes"
    owned = [old, *protected]
    try:
        for path in owned:
            path.parent.mkdir(parents=True, exist_ok=True)
            with path.open("xb") as handle:
                handle.write(payload)
        for path in [old, protected[0]]:
            os.utime(path, (1_000, 1_000))
        started = time.monotonic()
        simctl("launch", device, "org.example.Mapsake")
        deadline = started + 45
        while old.exists() and time.monotonic() < deadline:
            time.sleep(0.25)
        if old.exists():
            raise AssertionError("Shipping startup did not remove obsolete sharing scratch")
        elapsed = time.monotonic() - started
        if elapsed < 8:
            raise AssertionError("Cleanup ran before its post-launch delay")
        for path in protected:
            if path.read_bytes() != payload:
                raise AssertionError(f"Protected fixture changed: {path.name}")
        print(f"Release cleanup passed in {elapsed:.2f}s: old sharing removed; "
              "raw export, fresh sharing and Documents bytes preserved")
    finally:
        # Exact fixture paths only. The caller then removes its disposable simulator.
        for path in owned:
            path.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
