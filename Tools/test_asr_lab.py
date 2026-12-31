"""Build boundaries. Never bundle a reference transcript or a user's file."""
from pathlib import Path
import unittest

root=Path(__file__).resolve().parent.parent
def read(f):
    return (root/f).read_text(encoding="utf8")

class LabTests(unittest.TestCase):
    def test_apple_is_preserved(self):
        src=read("iOS/App/VoiceCapture.swift")
        self.assertIn("#if EM_ASR_LAB && targetEnvironment(simulator)",src)
        self.assertIn("SFSpeechRecognizer.requestAuthorization",src)
        self.assertIn("service.supportsOnDeviceRecognition",src)
        self.assertIn("requiresOnDeviceRecognition = true",src)
        self.assertNotIn("whisper",read("iOS/project.yml").lower())

    def test_cancel_and_stale(self):
        src=read("iOS/App/VoiceCapture.swift")
        self.assertIn("offlineJob?.cancel()",src)
        self.assertIn("self.generation == token",src)
        self.assertIn("self.draft.digest == digest",src)
        self.assertIn("self.offlineJob === job",src)
        self.assertIn("Task.detached",src)
        self.assertIn("abort_callback",read("iOS/ASRLab/Bridge.c"))

    def test_model_only(self):
        src=read("iOS/ASRLab/Bridge.c")+read("iOS/ASRLab/EmbeddedJob.swift")
        for word in ["country","Americans","bank","Flight","URLSession","https://","initial_prompt =","Speech.wav"]:
            self.assertNotIn(word,src)
        for word in ["whisper_full(","whisper_full_get_segment_t0","whisper_full_get_segment_t1",
                     "whisper_full_get_segment_text","ExtAudioFileRead","use_gpu = false","EMHasSignal"]:
            self.assertIn(word,src)

    def test_lipo_checks_both_inputs_before_the_arch_list(self):
        # -verify_arch takes a list of architectures through the end of argv.
        w=read(".github/workflows/asr-lab.yml")
        checks=[line.strip() for line in w.splitlines() if "-verify_arch" in line]
        self.assertEqual(checks,[
            'xcrun lipo "$app/EchoMind" -verify_arch arm64',
            'xcrun lipo "$app/Frameworks/whisper.framework/whisper" -verify_arch arm64',
        ])

    def test_build_is_isolated(self):
        w=read(".github/workflows/asr-lab.yml")
        for token in ["contains(github.event.head_commit.message, '[asr-export]')","visibility == 'public'",
                      "branches: [lab/embedded-asr]","runs-on: macos-26-intel","EM_ENV=asrlab","shasum -a 256",
                      "ARCHS=arm64 ONLY_ACTIVE_ARCH=NO","-verify_arch arm64",
                      "c77c5766f1cef09b6b7d47f21b546cbddd4157886b3b5d6d4f709e91e66c7c2b",
                      "af74fed13ea7f2d5ca2a39d9f58ec177713fafd7cab63aef4e27b79f3ceca80b"]:
            self.assertIn(token,w)
        for token in ["secrets.","pull_request","A01-v1","Flight.m4a"]:
            self.assertNotIn(token,w)
        self.assertIn("EM_ASR_LAB",read("Tools/stage_asr.py"))

if __name__=="__main__":unittest.main()
