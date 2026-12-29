"""Offline structural tests. Only Xcode can verify Apple SDK compilation and XCTest."""
from pathlib import Path
import json
import unittest

import yaml

ROOT = Path(__file__).resolve().parents[1]
IOS = ROOT / "iOS"


def spec():
    return yaml.safe_load((IOS / "project.yml").read_text(encoding="utf-8"))


class BuildContract(unittest.TestCase):
    def test_ui_motion_is_test_only(self):
        app = (IOS / "App/EchoMindApp.swift").read_text(encoding="utf8")
        test = (IOS / "UITests/LaunchTests.swift").read_text(encoding="utf8")
        self.assertIn("-EchoUITestStableFrames", test)
        debug = app.split("#if DEBUG")[-1].split("#endif")[0]
        self.assertIn("-EchoUITestStableFrames", debug)
        self.assertIn("UIView.setAnimationsEnabled(false)", debug)
        self.assertNotIn("setAnimationsEnabled", app.split("#endif")[-1])

    def test_core_reuse(self):
        for file in (ROOT / "CoreTests").glob("*.swift"):
            self.assertIn("@testable import EchoMind", file.read_text(encoding="utf-8"), file.name)

    def test_resource_isolation(self):
        source = (ROOT / "CoreTests/FixtureTests.swift").read_text(encoding="utf-8")
        self.assertIn("Bundle(for:", source)

    def test_targets_and_inputs(self):
        project = spec()
        targets = project["targets"]
        self.assertEqual(set(targets), {"EchoMind", "EchoTests", "EchoUITests"})
        self.assertEqual(project["options"]["deploymentTarget"]["iOS"], "17.0")
        self.assertEqual(project["settings"]["base"]["SWIFT_VERSION"], "6.0")
        self.assertEqual(set(project["schemes"]["EchoMind"]["test"]["targets"]),
                         {"EchoTests", "EchoUITests"})
        for name, target in targets.items():
            for source in target["sources"]:
                path = source if isinstance(source, str) else source["path"]
                self.assertTrue((IOS / path).exists(), path)
            if name != "EchoMind":
                self.assertIn({"target": "EchoMind"}, target["dependencies"])
        self.assertIn("App", targets["EchoMind"]["sources"])
        self.assertNotIn("A01-v1",str(targets["EchoMind"]["sources"]))
        self.assertIn("../Core", targets["EchoMind"]["sources"])
        self.assertIn("../CoreTests", targets["EchoTests"]["sources"])
        self.assertNotIn("Fixtures", str(targets["EchoMind"]["sources"]))

    def test_s01_resources(self):
        app = str(spec()["targets"]["EchoMind"]["sources"])
        for resource in ("001_initial.sql", "lexicon.sqlite", "lex-rank.json"):
            self.assertIn(resource, app)
        script = (ROOT / "Tools/ios.sh").read_text()
        self.assertLess(script.index("build_lexicon.py"), script.index('xcodegen" generate'))

    def test_lock(self):
        lock = IOS / "EchoMind.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
        pins = json.loads(lock.read_text())["pins"]
        self.assertEqual(len(pins), 1)
        pin = pins[0]
        self.assertEqual(pin["location"], spec()["packages"]["GRDB"]["url"])
        self.assertEqual(pin["state"]["version"], spec()["packages"]["GRDB"]["exactVersion"])
        self.assertEqual(pin["state"]["revision"], "ba709ef3c4976c5bde0eea7e997d6a7e31ac1c8d")

    def test_native_inputs(self):
        lines = (ROOT / "Resources/D114.txt").read_text(encoding="utf-8").splitlines()
        self.assertEqual([line.index("bank") for line in lines], [14, 21])
        self.assertEqual(len(list((ROOT / "preflight/licenses").glob("WordNet*.txt"))), 1)
        self.assertIn("@main", (IOS / "App/EchoMindApp.swift").read_text(encoding="utf-8"))
        for file in (ROOT / "CoreTests").glob("*.swift"):
            self.assertIn("@testable import EchoMind", file.read_text(encoding="utf-8"))

    def test_manual_ci(self):
        raw = (ROOT / ".github/workflows/ios.yml").read_text(encoding="utf-8")
        job = yaml.safe_load(raw)
        self.assertEqual(list(job["on"]), ["workflow_dispatch"])
        self.assertEqual(job["permissions"], {"contents": "read"})
        self.assertNotIn("secrets.", raw)
        self.assertEqual(len(job["jobs"]), 1)
        self.assertEqual(job["jobs"]["simulator"]["timeout-minutes"], 60)
        for step in job["jobs"]["simulator"]["steps"]:
            if "uses" in step:
                self.assertRegex(step["uses"], r"^actions/(checkout|upload-artifact)@[a-f0-9]{40}$")
        self.assertIn("refs/heads/main", raw)
        self.assertFalse(job["on"]["workflow_dispatch"]["inputs"]["approved"]["default"])
        self.assertIn("inputs.approved == true", job["jobs"]["simulator"]["if"])
        self.assertIn("github.event.repository.visibility == 'public'", job["jobs"]["simulator"]["if"])
        self.assertNotIn("strategy", job["jobs"]["simulator"])
        hosts = job["on"]["workflow_dispatch"]["inputs"]["host"]
        self.assertEqual(hosts["options"], ["macos-26", "macos-26-intel", "macos-15"])
        self.assertEqual(hosts["default"], "macos-26")
        self.assertEqual(job["jobs"]["simulator"]["runs-on"],
                         "${{ inputs.host == 'macos-26-intel' && 'macos-26-intel' || inputs.host == 'macos-15' && 'macos-15' || 'macos-26' }}")
        for tool in ("verify_evidence.py", "select_simulator.py", "VerifyMovie.swift"):
            self.assertTrue((ROOT / "Tools" / tool).is_file(), tool)
        self.assertIn("retention-days: 2", raw)

    def test_sprint_connections(self):
        app = ROOT / "iOS/App"
        today = (app / "TodayPage.swift").read_text("utf8")
        settings = (app / "SettingsPage.swift").read_text("utf8")
        for token in ('AdviceSettingsSection()', '本机数据说明','隐私与数据','settings.about'):
            self.assertIn(token,settings)
        for token in ('flow.startImage()', 'ReviewPanel(', 'SampleCard(audio:true)', 'sample.listen'):
            self.assertIn(token,today)
        self.assertIn("ListeningButton()", (app / "MaterialLibrary.swift").read_text("utf8"))
        collection = (app / "StudyData.swift").read_text("utf8")
        for token in ('MaterialLibrary(', 'ReviewPanel(', 'store.reclaimPhotos()'):
            self.assertIn(token,collection)
        self.assertIn('MoveSheet(', (app / "WordPages.swift").read_text("utf8"))
        self.assertIn('AudioStrip(', (app / "StudyReader.swift").read_text("utf8"))

    def test_checkpoint_and_filter(self):
        src = (IOS / "App/ReaderModel.swift").read_text("utf8")
        record = src.split("func record() {")[1].split("func complete()")[0]
        self.assertIn("progress = nil\n            await data?.refresh()",record)
        library = (IOS / "App/MaterialLibrary.swift").read_text("utf8")
        self.assertNotIn("visible.last",library)

    def test_demo_entry(self):
        wrapper = (ROOT / "Tools/open-demo.sh").read_text("utf8")
        ci = (ROOT / "Tools/ios.sh").read_text("utf8")
        for line in ci.splitlines():
            if "xcodegen.zip" in line or "xcodegen/bin/xcodegen" in line:
                self.assertIn(line,wrapper)
        self.assertIn("python3 Tools/test_lexicon.py",wrapper)
        self.assertIn("-onlyUsePackageVersionsFromResolvedFile",wrapper)
        self.assertIn("open iOS/EchoMind.xcodeproj",wrapper)
        self.assertNotIn("simctl delete",wrapper)

    def test_real_photo_import(self):
        shell = (ROOT/"Tools/ios.sh").read_text("utf8")
        self.assertIn('simctl addmedia "$udid"', shell)
        self.assertIn("MakePhoto.swift", shell)
        ui = (ROOT/"iOS/UITests/LaunchTests.swift").read_text("utf8")
        for token in ("testSystemPhotoImport", "today.image", "photo.read", "29-system", "30-calibration","31-reopened"):
            self.assertIn(token,ui)

    def test_review_state_labels(self):
        screen = (IOS/"App/ReviewScreen.swift").read_text("utf8")
        model = (IOS/"App/ReviewStore.swift").read_text("utf8")
        self.assertEqual(screen.count("ReviewButton(title:page.actionTitle,"),2)
        for title in ("开始复习","开始新学","继续学习","继续自评","继续订正","继续查看反馈"):
            self.assertIn(title,model,title)

    def test_signed_simulator_vault(self):
        script = (ROOT/"Tools/ios.sh").read_text("utf8")
        self.assertNotIn("CODE_SIGNING_ALLOWED=NO",script)
        self.assertIn("CODE_SIGNING_ALLOWED=YES",script)
        self.assertIn("testBYOKSystemKeychain",(IOS/"AppTests/AdviceTests.swift").read_text("utf8"))

    def test_official_byok(self):
        app = ROOT/"iOS/App"
        sources = "\n".join(f.read_text("utf8") for f in app.glob("*.swift"))
        for token in ("https://api.deepseek.com/chat/completions", "SecItemAdd", "SecItemDelete",
                      "kSecAttrAccessibleWhenUnlockedThisDeviceOnly","SecureField","advice.test",
                      "advice.clear","willPerformHTTPRedirection","deepseek-flash"):
            self.assertIn(token,sources,token)
        for token in ("agi.tongji.edu.cn","TONGJI_API_KEY","ECHO_TONGJI_DEMO","127.0.0.1:18443"):
            self.assertNotIn(token,sources,token)
        self.assertNotIn("ECHO_TONGJI_DEMO",(ROOT/"iOS/project.yml").read_text("utf8"))

    def test_advice_screen_contract(self):
        app = ROOT/"iOS/App"
        ui = (app/"AdviceInterface.swift").read_text("utf8")
        for k in ("advice.send", "advice.recommend", "advice.revoke","advice.confirmRevoke",
                  "advice.cancel", "advice.failure", "advice.settings", "advice.revoked", "safeAreaInset"):
            self.assertIn(k,ui)
        replay = (app/"AdviceReplay.swift").read_text("utf8")
        self.assertTrue(replay.startswith("#if DEBUG && targetEnvironment(simulator)"))
        self.assertIn("of the river",replay)
        self.assertIn("to deposit cash",replay)
        self.assertNotIn("api.deepseek.com",replay)
        self.assertIn("回放",ui)
        self.assertIn("testAdviceFailure",(ROOT/"iOS/UITests/LaunchTests.swift").read_text("utf8"))

    def test_stage8(self):
        db = (IOS/"App/StudyData.swift").read_text("utf8")
        self.assertRegex(db,r"(?s)#if DEBUG.*-EchoCourseFlow.*#endif")
        audio = (IOS/"App/AudioStrip.swift").read_text("utf8")
        for token in ("ListeningResource.available","static let url = resolve(","sample.listen","audio.position","audio.toggle","Theme.listening"):
            self.assertIn(token, audio)
        ui = (IOS/"UITests/LaunchTests.swift").read_text("utf8")
        for token in ("testD114LearningJourney", "review.retry","review.original","review.option.1","review.option.0","review.score"):
            self.assertIn(token,ui)

    def test_batch_build(self):
        doc = yaml.safe_load((ROOT / ".github/workflows/ios.yml").read_text())
        self.assertTrue(doc["on"]["workflow_dispatch"]["inputs"]["release"]["default"])
        release = next(x for x in doc["jobs"]["simulator"]["steps"] if x.get("run") == "bash Tools/ios.sh release")
        self.assertEqual(release["if"], "inputs.release == true")

    def test_release_is_independent_of_boot(self):
        job = yaml.safe_load((ROOT / ".github/workflows/ios.yml").read_text(encoding="utf-8"))
        steps = [s.get("run") for s in job["jobs"]["simulator"]["steps"]]
        self.assertIn("bash Tools/ios.sh test", steps)
        self.assertIn("bash Tools/ios.sh release", steps)
        self.assertIn("generic/platform=iOS Simulator", (ROOT / "Tools/ios.sh").read_text())

    def test_inactive_tab_icons(self):
        tabs = (IOS / "App/EchoMindApp.swift").read_text(encoding="utf-8")
        self.assertIn(".environment(\\.symbolVariants, .none)", tabs)
        self.assertIn('section.symbol + ".fill"', tabs)

    def test_evidence_steps(self):
        script = (ROOT / "Tools/ios.sh").read_text(encoding="utf-8")
        for token in ("build-for-testing", "test-without-building", "recordVideo", "export attachments",
                      "-onlyUsePackageVersionsFromResolvedFile", "shasum -a 256", "bootstatus"):
            self.assertIn(token, script)
        self.assertNotIn("DEEPSEEK_API_KEY", script)


if __name__ == "__main__":
    unittest.main(verbosity=2)
