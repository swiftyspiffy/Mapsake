#!/usr/bin/env python3
import unittest
from unittest.mock import patch
import subprocess
from xcode_idle import idle, idle_device_bridge


SIM = "00000000-0000-0000-0000-000000000001"
BRIDGE = ("/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild test-without-building "
          "-only-testing AgentDeviceRunnerUITests/RunnerTests/testCommand -test-timeouts-enabled NO "
          "-xctestrun /tmp/AgentDeviceRunner.env.session-fixture.xctestrun "
          f"-destination platform=iOS Simulator,id={SIM}")


class XcodeIdleTests(unittest.TestCase):
    def test_only_idle_control_of_another_simulator_is_exempt(self):
        self.assertTrue(idle_device_bridge(0.1, BRIDGE))
        self.assertFalse(idle_device_bridge(3.0, BRIDGE))
        self.assertFalse(idle_device_bridge(0, BRIDGE, SIM))
        for command in [BRIDGE.replace("test-without-building", "archive"),
                        BRIDGE.replace("platform=iOS Simulator,", "platform=iOS,"),
                        BRIDGE.replace("testCommand", "testSomethingElse"),
                        BRIDGE.replace("session-", "other-"),
                        BRIDGE.replace("enabled NO", "enabled YES"),
                        BRIDGE + " -only-testing OtherTests",
                        BRIDGE + " -only-testing:OtherTests",
                        "xcodebuild build", "xcodebuild -project Mapsake.xcodeproj archive"]:
            with self.subTest(command=command):
                self.assertFalse(idle_device_bridge(0, command))

    @patch("xcode_idle.subprocess.run", return_value=subprocess.CompletedProcess([], 0, "1\n2\n"))
    @patch("xcode_idle.subprocess.check_output")
    def test_other_build_or_busy_group_blocks(self, output, _):
        output.return_value = f"0.1 {BRIDGE}\n0.1 {BRIDGE}"
        self.assertTrue(idle())
        output.return_value = f"2.0 {BRIDGE}\n2.0 {BRIDGE}"
        self.assertFalse(idle())
        output.return_value = f"0.0 {BRIDGE}\n0.0 xcodebuild build"
        self.assertFalse(idle())


if __name__ == "__main__":
    unittest.main()
