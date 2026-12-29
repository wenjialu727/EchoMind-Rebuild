import json
from pathlib import Path
import sqlite3
import unittest

ROOT = Path(__file__).resolve().parents[1] / "Resources/Generated"


class Lexicon(unittest.TestCase):
    def setUp(self):
        path = ROOT / "lexicon.sqlite"
        self.assertTrue(path.is_file(), "real packaged dictionary missing")
        self.db = sqlite3.connect(path.as_uri()+"?mode=ro", uri=True)
        self.addCleanup(self.db.close)

    def test_coverage(self):
        self.assertEqual(self.db.execute("SELECT count(*) FROM lex_sense").fetchone()[0], 206941)
        self.assertEqual(self.db.execute("SELECT count(DISTINCT sense_key) FROM lex_translation").fetchone()[0], 77708)
        with self.assertRaises(sqlite3.OperationalError):
            self.db.execute("DELETE FROM lex_form")

    def test_bank(self):
        rows = self.db.execute("SELECT sense_key FROM lex_form WHERE form_key='bank'").fetchall()
        self.assertEqual(len(rows), 18)
        for key,zh in [('bank%1:14:00::','银行'),('bank%1:17:01::','岸')]:
            self.assertIn((key,),rows)
            self.assertIn((zh,), self.db.execute("SELECT zh FROM lex_translation WHERE lemma_key='bank' AND sense_key=?", (key,)).fetchall())
        self.assertFalse(self.db.execute("SELECT 1 FROM lex_form WHERE form_key='zzznosuchword'").fetchall())

    def test_rules(self):
        for form,base in [('went','go'),('children','child'),('running','run')]:
            self.assertIn((base,),self.db.execute("SELECT base_key FROM lex_exception WHERE form_key=?", (form,)).fetchall())
        meta = json.loads((ROOT/'lex-rank.json').read_text())
        self.assertEqual(self.db.execute("SELECT build_id FROM lex_meta").fetchone()[0],meta["buildID"])
        self.assertIn("bank%1:14:00::",meta["frequency"])


if __name__ == '__main__':
    unittest.main()
