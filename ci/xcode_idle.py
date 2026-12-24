#!/usr/bin/env python3
"""Check for competing builds without stopping long-lived device sessions."""
from pathlib import Path
import re
import subprocess
import sys


def idle_device_bridge(cpu, command, destination=""):
    # The simulator control bridge leaves one XCTest command running
    # indefinitely. Any other XCTest invocation still blocks.
    args = command.split()
    if len(args) < 2 or Path(args[0]).name != "xcodebuild" or args[1] != "test-without-building":
        return False

    def value(flag):
        if args.count(flag) != 1 or args.index(flag) + 1 == len(args):
            return ""
        return args[args.index(flag) + 1]

    target = re.search(r" -destination platform=iOS Simulator,id=([0-9A-Fa-f-]{36})(?: |$)", command)
    return (0 <= cpu <= 2
            and value("-only-testing") == "AgentDeviceRunnerUITests/RunnerTests/testCommand"
            and not any(a.startswith("-only-testing:") for a in args)
            and value("-test-timeouts-enabled") == "NO"
            and args.count("-destination") == 1 and target is not None
            and target[1].lower() != destination.lower()
            and Path(value("-xctestrun")).name.startswith("AgentDeviceRunner.env.session-"))


def idle(destination=""):
    found = subprocess.run(["pgrep", "-x", "xcodebuild"], capture_output=True, text=True)
    if found.returncode == 1:
        return True
    found.check_returncode()
    pids = found.stdout.split()
    if not pids:
        return False
    output = subprocess.check_output(
        ["ps", "-ww", "-p", ",".join(pids), "-o", "pcpu=,command="], text=True)
    rows = [line.split(None, 1) for line in output.splitlines()]
    return (len(rows) == len(pids)
            and all(idle_device_bridge(float(cpu), cmd, destination) for cpu, cmd in rows)
            and sum(float(cpu) for cpu, _ in rows) <= 3)


if __name__ == "__main__":
    sys.exit(0 if idle(sys.argv[1] if len(sys.argv) > 1 else "") else 1)
