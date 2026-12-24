#!/usr/bin/env python3
import importlib.util
import pathlib
import unittest

spec = importlib.util.spec_from_file_location("verdict", pathlib.Path(__file__).with_name("verify-xctest-summary.py"))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class XCTestVerdictTests(unittest.TestCase):
    def testPassWithAnExpectedPlatformSkip(self):
        module.verify(dict(result="Passed", passedTests=4, failedTests=0, skippedTests=2))

    def testFailedAssertionCannotPassEvenWhenTheCommandReturnedSuccess(self):
        with self.assertRaises(ValueError):
            module.verify(dict(result="Failed", passedTests=0, failedTests=1, skippedTests=0))

    def testFailureCountsOverrideASuccessLabel(self):
        with self.assertRaises(ValueError):
            module.verify(dict(result="Passed", passedTests=10, failedTests=1, skippedTests=0))

    def testAllSkippedOrAnInterruptedRunCannotPass(self):
        for value in [dict(result="Passed", passedTests=0, failedTests=0, skippedTests=4),
                      dict(result="Failed", passedTests=4, failedTests=0, skippedTests=0)]:
            with self.subTest(value=value), self.assertRaises(ValueError):
                module.verify(value)

    def testUnknownOrMalformedVerdictsCannotPass(self):
        for value in [{}, dict(result="Passed", passedTests=True, failedTests=0, skippedTests=0),
                      dict(result="Passed", passedTests=2, failedTests=-1, skippedTests=0)]:
            with self.subTest(value=value), self.assertRaises(ValueError):
                module.verify(value)


if __name__ == "__main__":
    unittest.main()
