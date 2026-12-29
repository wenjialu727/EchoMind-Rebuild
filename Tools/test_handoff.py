import hashlib
from pathlib import Path
import tempfile
import unittest


class Handoff(unittest.TestCase):
    def test_identity_and_scope(self):
        from handoff import verify
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder)
            revision = "d"*40
            (base/"revision.txt").write_text("commit="+revision+"\nlayout=regular image=test run=111 attempt=1\n")
            (base/"status.txt").write_text("phase=complete\nexit=0\n")
            def seal():
                (base/"SHA256SUMS.txt").write_text("".join(
                    hashlib.sha256(f.read_bytes()).hexdigest()+"  ./"+f.name+"\n"
                    for f in base.glob("*.txt") if f.name!="SHA256SUMS.txt"))
            expected = {"revision.txt","status.txt"}
            seal()
            verify(base,revision,expected)
            with self.assertRaises(ValueError):
                verify(base,"c"*40,expected)
            with self.assertRaises(ValueError):
                verify(base,revision,expected | {"navigation.mov"})
            (base/"status.txt").write_text("phase=test-complete\nexit=0\n")
            with self.assertRaises(ValueError):
                verify(base,revision,expected)
            seal()
            with self.assertRaises(ValueError):
                verify(base,revision,expected)
            (base/"status.txt").write_text("phase=complete\nexit=0\n")
            (base/"other.txt").write_text("private")
            seal()
            with self.assertRaises(ValueError):
                verify(base,revision,expected)


if __name__=="__main__":
    unittest.main()
