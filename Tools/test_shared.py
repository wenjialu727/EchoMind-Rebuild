"""Exercise the exact read statements shipped with the app on an isolated disk database."""
import re
import sqlite3
import unittest
from pathlib import Path
import test_storage
from test_storage import connect


class Shared(unittest.TestCase):
    setUp = test_storage.Storage.setUp

    def query(self, name):
        path = Path(__file__).resolve().parents[1] / 'iOS/App/SharedReader.swift'
        sql = dict(re.findall(r'let (\w+) = """\s*(.*?)\s*"""', path.read_text('utf8'), re.S))[name]
        return self.db.execute(sql, {"day": "2027-01-01"}).fetchall()

    def seed(self):
        with self.db:
            for n in range(8):
                self.db.execute("""INSERT INTO material(id,kind,source,title,current_no,state,created_at,updated_at,last_opened_at)
                    VALUES (?,'reading','text','title',1,?,1,1,?)""",(str(n),'done' if n==7 else 'active',n))
                self.db.execute("INSERT INTO material_version VALUES (?,1,'bank river','x',1)",(str(n),))

    def test_library(self):
        self.seed()
        self.assertEqual(len(self.query("library")),8)
        self.assertEqual([r[0] for r in self.query("recent")],list("65432"))
        self.assertEqual(self.query("broken"),[])
        self.db.execute("PRAGMA foreign_keys=OFF")
        with self.db:
            self.db.execute("DELETE FROM material_version WHERE material_id='2'")
        self.assertTrue(self.query("broken"))

    def test_snapshot(self):
        self.seed()
        self.db.execute("BEGIN")
        self.assertEqual(len(self.query("library")),8)
        self.assertEqual(self.query("daily")[0][:5],(0,0,0,0,0))
        self.db.rollback()
        self.db.execute('PRAGMA journal_mode=WAL')
        self.db.execute('BEGIN')
        self.query("recent")
        other = connect(self.path)
        try:
            with other:
                other.execute("INSERT INTO day_ledger(day,completed,fresh_used) VALUES ('2027-01-01',2,2)")
                other.execute("DELETE FROM material WHERE id='6'")
        finally:
            other.close()
        self.assertEqual(len(self.query("library")),8)
        self.assertEqual(self.query("daily")[0][3:5],(0,0))
        self.db.rollback()
        self.assertEqual(len(self.query("library")),7)
        self.assertEqual(self.query("daily")[0][3:5],(2,2))

    def test_ledger_error(self):
        self.seed()
        self.db.set_authorizer(lambda op,t,*_: sqlite3.SQLITE_DENY if t=='day_ledger' else sqlite3.SQLITE_OK)
        with self.assertRaises(sqlite3.DatabaseError):
            self.query("daily")
        self.assertEqual(len(self.query("recent")),5)
        self.assertEqual(self.query("words"),[])
        self.db.set_authorizer(None)
        self.assertEqual(self.query("daily")[0][3:5],(0,0))

    def test_missing_ledger_with_attempt(self):
        with self.db:
            self.db.execute("""INSERT INTO learning_card(id,kind,display_word,search_key,meaning,created_at,last_saved_at)
                              VALUES ('a','personal','bank','bank','shore',1,1)""")
            self.db.execute("""INSERT INTO review_question VALUES ('q','a',NULL,'2027-01-01',1,'UTC','fresh',
                              'recall','bank','shore',NULL,NULL,1,0)""")
            self.db.execute("INSERT INTO first_attempt VALUES ('q','a','2027-01-01',2,'UTC','yes',1,1,'2027-01-02',1)")
        self.assertEqual(self.query("daily"),[])
        self.assertEqual(len(self.query("words")),1)

    def test_reopen(self):
        with self.db:
            for i in range(9):
                self.db.execute("""INSERT INTO learning_card(id,kind,display_word,search_key,meaning,created_at,last_saved_at,
                    paused,last_day,due_day,rotation) VALUES (?,'personal','bank','bank',?,1,?,?,?,?,?)""",
                    (str(i),str(i),i,int(i==8),'2026-12-30' if i<2 else None,
                     ['2027-01-01','2027-01-02'][i] if i<2 else None,int(i<2)))
            self.db.execute("INSERT INTO day_ledger VALUES ('2027-01-01',2,2,1,0,1,1)")
        self.db.close()
        self.db = connect(self.path)
        self.addCleanup(self.db.close)
        self.assertEqual(self.query("daily"),[(9,1,6,2,2,1,1,1)])
        self.assertEqual(len(self.query("words")),9)
        self.assertEqual(self.query("words")[0][0],"8")


if __name__ == "__main__":
    unittest.main()
