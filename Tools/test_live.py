import unittest, json
from pathlib import Path
from verify_live import validate_live, SCREENS_LIVE

class Live(unittest.TestCase):
    def setUp(self):
        self.records=[dict(candidateId="c1",evidence="of the river",milliseconds=1240,model="deepseek-flash",status=200,requestedUTC="2026-12-29T10:00:00Z"),
                      dict(candidateId="c2",evidence="deposit cash",milliseconds=1780,model="deepseek-flash",status=200,requestedUTC="2026-12-29T10:00:00Z")]
    def test_live(self):
        self.assertEqual(len(SCREENS_LIVE),5)
        validate_live(self.records)
        for values in [[],self.records[:1],self.records[::-1],self.records*2]:
            with self.assertRaises(ValueError):validate_live(values)
    def test_real_timestamp_required(self):
        del self.records[0]["requestedUTC"]
        with self.assertRaises(ValueError):validate_live(self.records)
    def test_no_private_metadata(self):
        for patch in [dict(status=403),dict(evidence="bank"),dict(model="replay"),dict(evidence="imaginary"),
                      dict(candidateId="c2"),dict(milliseconds=-1),dict(header="hidden")]:
            with self.assertRaises(ValueError):validate_live([self.records[0]|patch,self.records[1]])
    def test_reuse_booted_device(self):
        root=Path(__file__).resolve().parents[1]
        live=(root/"Tools/live.sh").read_text()
        self.assertIn("live-udid",live)
        self.assertIn("live-udid",(root/"Tools/ios.sh").read_text())
        self.assertNotIn("simctl create",live)
        self.assertIn("simctl delete",live)
        self.assertIn("testDeepSeekLive.*started",live)
        self.assertIn("S61-c1.used",live)
    def test_review_sync_and_partial_evidence(self):
        root=Path(__file__).resolve().parents[1]
        ui=(root/"iOS/UITests/LaunchTests.swift").read_text("utf8")
        self.assertIn("waitForFeedback()",ui)
        self.assertIn("partial-live",(root/"Tools/live.sh").read_text())
        self.assertIn("partial-live",(root/".github/workflows/live.yml").read_text())
        self.assertNotIn("partial-live",(root/"Tools/handoff.py").read_text())
    def test_live_deadline_isolated(self):
        root=Path(__file__).resolve().parents[1]
        swift=(root/"iOS/App/ProxyTransport.swift").read_text()
        self.assertIn("config:liveConfiguration()",swift)
        self.assertIn("config.timeoutIntervalForResource = 8",swift)
        self.assertIn("config.timeoutIntervalForResource = 25",swift)
    def test_separation(self):
        root=Path(__file__).resolve().parents[1]
        y=(root/".github/workflows/live.yml").read_text()
        self.assertIn("environment: echomind-live",y)
        self.assertEqual(y.count("secrets.DEEPSEEK_API_KEY"),1)
        self.assertNotIn("pull_request",y)
        self.assertLess(y.index("bash Tools/ios.sh prepare"),y.index("bash Tools/live.sh"))
        self.assertLess(y.index("bash Tools/live.sh"),y.index("bash Tools/ios.sh resume"))
        self.assertIn("phase=prepared",(root/"Tools/live.sh").read_text())
        self.assertIn("-skip-testing:EchoUITests/LaunchTests/testDeepSeekLive",(root/"Tools/ios.sh").read_text())
        self.assertIn("-only-testing:EchoUITests/LaunchTests/testDeepSeekLive",(root/"Tools/live.sh").read_text())
        self.assertIn("timeout-minutes: 22",y)
        self.assertIn("timeout-minutes: 38",y)
        self.assertIn("S61-failure.txt",(root/"Tools/live.sh").read_text())
        self.assertIn("S61-failure.txt",(root/"iOS/App/AdviceReplay.swift").read_text())
        self.assertNotIn("SIMCTL_CHILD_", (root/"Tools/live.sh").read_text())
