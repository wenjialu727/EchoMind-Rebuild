"""Run the app's T01/T02 SQL on real files. No user data or network."""
import re
import sqlite3
import unittest
from pathlib import Path
import test_storage


class TextImport(unittest.TestCase):
    setUp = test_storage.Storage.setUp

    def run_sql(self, key, **args):
        path = Path(__file__).resolve().parents[1]/"iOS/App/TextStore.swift"
        statements = dict(re.findall(r'let (\w+) = """\s*(.*?)\s*"""',path.read_text("utf8"),re.S))
        values = dict(id="d",rev=1,title="First",body="A",now=1,mid="m",digest="x",active=1)
        values.update(args)
        return self.db.execute(statements[key],values)

    def seed(self):
        with self.db:
            self.run_sql("createDraft")

    def commit_text(self, **kw):
        with self.db:
            self.db.execute("BEGIN IMMEDIATE")
            if self.run_sql("receipt",**kw).fetchone():
                return False
            for key in ("insertMaterial","insertVersion","recordImport","removeDraft"):
                if self.run_sql(key,**kw).rowcount != 1:
                    raise ValueError("stale")
            return True

    def counts(self):
        return [self.db.execute("SELECT count(*) FROM "+t).fetchone()[0]
                for t in ["draft","material","material_version","operation_receipt"]]

    def test_version_guard(self):
        self.seed()
        with self.db:
            self.assertEqual(self.run_sql("updateDraft",body="B").rowcount,1)
            self.assertEqual(self.run_sql("updateDraft",body="old").rowcount,0)
            self.assertEqual(self.run_sql("removeDraft").rowcount,0)
        self.assertRaises(ValueError,self.commit_text)
        self.assertEqual(self.counts(),[1,0,0,0])
        self.assertEqual(self.db.execute("SELECT body,revision FROM draft").fetchone(),("B",2))

    def test_receipt_reopen(self):
        self.seed()
        self.assertTrue(self.commit_text())
        self.db.close()
        self.db=test_storage.connect(self.path)
        self.addCleanup(self.db.close)
        self.assertFalse(self.commit_text(mid="other"))
        self.assertEqual(self.run_sql("updateDraft").rowcount,0)
        self.assertEqual(self.counts(),[0,1,1,1])
        self.assertEqual(self.db.execute("SELECT state,last_opened_at FROM material").fetchone(),("active",1))

    def test_rollback(self):
        self.seed()
        for table in ["material","material_version","operation_receipt","draft"]:
            event="DELETE" if table=="draft" else "INSERT"
            self.db.execute(f"CREATE TRIGGER fault BEFORE {event} ON {table} BEGIN SELECT RAISE(ABORT,'fault'); END")
            self.assertRaises(sqlite3.IntegrityError,self.commit_text)
            self.assertEqual(self.counts(),[1,0,0,0])
            self.db.execute("DROP TRIGGER fault")
        self.assertTrue(self.commit_text(active=0))
        self.assertEqual(self.db.execute("SELECT state,last_opened_at FROM material").fetchone(),("new",None))

    def test_current_only(self):
        self.seed()
        self.commit_text()
        self.assertEqual(len(self.run_sql("matches").fetchall()),1)
        with self.db:
            self.db.execute("INSERT INTO material_version VALUES ('m',2,'changed','y',2)")
            self.db.execute("UPDATE material SET current_no=2")
        self.assertEqual(self.run_sql("matches").fetchall(),[])
        self.assertEqual(len(self.run_sql("matches",digest="y").fetchall()),1)


if __name__ == "__main__":
    unittest.main()
