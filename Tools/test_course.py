import hashlib
import json
import tempfile
import unittest
from pathlib import Path


class CourseGate(unittest.TestCase):
    def test_performance(self):
        from course_gate import rates, LIMITS
        raw = {key:[limit]*19 + [3000] for key,limit in LIMITS.items()}
        self.assertEqual(rates(raw), LIMITS)
        for bad in ([1]*19, [1]*18+[3000,3000], [1]*19+[None], [True]*20, [float('inf')]*20):
            with self.assertRaises(ValueError):
                rates(dict(raw,cold=bad))

    def test_missing_evidence(self):
        from course_gate import check, REQUIRED, LIMITS
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            manifest = {"revision":"a"*40, "proof":{}}
            for key in REQUIRED:
                path = root / key
                path.write_text(json.dumps({k:[1]*20 for k in LIMITS}) if key=="performance" else key)
                manifest["proof"][key] = {"path":key,"sha256":hashlib.sha256(path.read_bytes()).hexdigest()}
            self.assertEqual(check(root,manifest,"a"*40),[])
            for key in ("live-ai","ocr-comparison","https-trace"):
                file = root/key
                file.unlink()
                self.assertIn(key,check(root,manifest,"a"*40))
                file.write_text("tampered")
                self.assertIn(key,check(root,manifest,"a"*40))
            self.assertIn("revision",check(root,manifest,"b"*40))

    def test_no_reuse_or_traversal(self):
        from course_gate import check
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root/"shared").write_text("fixture")
            entry = {"path":"shared","sha256":hashlib.sha256(b"fixture").hexdigest()}
            bad = {"revision":"b"*40,"proof":{"live-ai":entry,"https-trace":entry,
                   "ocr-comparison":dict(entry,path="../"+root.name+"/shared")}}
            errors = check(root,bad,"b"*40)
            self.assertIn("ocr-comparison",errors)
            self.assertTrue({"live-ai","https-trace"} & set(errors))


if __name__ == "__main__":
    unittest.main()
