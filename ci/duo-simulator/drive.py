#!/usr/bin/env python3
"""Deliver requested hinge events to one disposable Duo simulator, and retain receipts."""
import json
from pathlib import Path
import subprocess
import sys
import time

device, helper = sys.argv[1:]
evidence = Path(helper).parent
active_display = "primary"
devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "--json"]))
matches = [d for runtime, values in devices["devices"].items() for d in values
           if d["udid"] == device and runtime.endswith("iOS-27-1")
           and d.get("deviceTypeIdentifier", "").endswith(".iPhone-Duo")
           and d["name"].startswith("Mapsake Duo Fold ")]
if len(matches) != 1:
    raise SystemExit("Refusing a device outside this disposable Duo test lane")
containers = Path.home() / "Library/Developer/CoreSimulator/Devices" / device / "data/Containers/Data/Application"
completed = set()
while True:
    for request in containers.glob("*/Documents/mapsake-duo-request.json"):
        payload = json.loads(request.read_text())
        sequence, angle = payload["sequence"], payload.get("angle")
        orientation = payload.get("orientation")
        capture = payload.get("capture")
        key = (str(request), sequence)
        if key in completed:
            continue
        if not isinstance(sequence, int):
            raise SystemExit("Unexpected hinge request")
        if angle in (0, 90, 180) and orientation is None and capture is None:
            subprocess.run(["xcrun", "simctl", "spawn", device, helper, "set", str(angle)], check=True)
            active_display = "primary" if angle == 0 else "primary-1"
        elif orientation in ("portrait", "landscapeLeft") and angle is None and capture is None:
            subprocess.run(["xcrun", "devicectl", "device", "orientation", "set",
                            "--device", device, orientation, "--timeout", "10"], check=True,
                           stdout=sys.stderr)
        elif isinstance(capture, str) and angle is None and orientation is None:
            subprocess.run(["xcrun", "simctl", "io", device, "screenshot",
                            "--display=" + active_display, str(evidence / f"display-{sequence}.png")],
                           check=True, stdout=sys.stderr)
        else:
            raise SystemExit("Unexpected Duo event")
        # Let the system deliver the event before XCTest asserts layout/draft continuity.
        time.sleep(1.5)
        response = request.with_name("mapsake-duo-response.json")
        temporary = response.with_suffix(".tmp")
        temporary.write_text(json.dumps(payload))
        temporary.replace(response)
        completed.add(key)
        print(json.dumps({**payload, "device": device,
                          "eventDeliveredAt": time.time()}), flush=True)
    time.sleep(0.1)
