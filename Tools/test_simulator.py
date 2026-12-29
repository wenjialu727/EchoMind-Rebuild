import unittest
from select_simulator import select


class SelectionTests(unittest.TestCase):
    data = {"runtimes": [
        {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-26-0", "version": "26.0", "isAvailable": True},
        {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-26-1", "version": "26.1", "isAvailable": False}
    ], "devicetypes": [
        {"identifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-17", "minRuntimeVersionString": "26.0"},
        {"identifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation", "minRuntimeVersionString": "15.4"}
    ]}

    def test_ax_startup_only(self):
        from simulator_retry import startup_failure
        log = "Executed 102 tests, with 0 failures\nEchoUITests-Runner Failed to initialize for UI testing: Timed out waiting for AX loaded notification"
        self.assertTrue(startup_failure(log))
        self.assertFalse(startup_failure(log + "\nTest Case '-[EchoUITests.LaunchTests testFourTabsAndReturn]' started."))
        self.assertFalse(startup_failure(log + "\nTest Case 'bad' failed (1 second)."))
        self.assertFalse(startup_failure(log.replace("0 failures","1 failure")))
        self.assertFalse(startup_failure("network timeout"))

    def test_small(self):
        device, runtime = select(self.data, "compact")
        self.assertTrue(device.endswith("SE-3rd-generation"))
        self.assertTrue(runtime.endswith("26-0"))

    def test_no_substitution(self):
        with self.assertRaises(ValueError):
            select(dict(self.data, devicetypes=self.data["devicetypes"][:1]), "compact")

    def test_regular(self):
        self.assertTrue(select(self.data, "regular")[0].endswith("iPhone-17"))


if __name__ == "__main__":
    unittest.main()
