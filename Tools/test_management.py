import re
import sqlite3
import unittest
from pathlib import Path

root = Path(__file__).resolve().parents[1]

class Management(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(":memory:")
        self.addCleanup(self.db.close)
        self.db.execute("PRAGMA foreign_keys=ON")
        self.db.executescript((root/"Resources/001_initial.sql").read_text())
        self.db.executescript("""
        INSERT INTO learning_card(id,kind,display_word,search_key,meaning,created_at,last_saved_at)
          VALUES('a','personal','bank','bank','shore',1,1),('b','personal','bank','bank','money',2,2);
        INSERT INTO occurrence VALUES ('x','old',1,NULL,NULL,'reading','gone','bank',0,0,4,'bank',1);
        INSERT INTO card_context VALUES ('a','x',1),('b','x',2);
        INSERT INTO review_question(id,card_id,occurrence_id,issued_day,issued_at,zone,category,mode,word,meaning,rule_version)
          VALUES('q','a','x','2026-01-01',1,'UTC','fresh','recall','bank','shore',1);
        INSERT INTO day_ledger(day,completed,fresh_used) VALUES('2026-01-01',1,1);
        """)

    def run_sql(self, name, **params):
        src = (root/"iOS/App/CardStore.swift").read_text(encoding="utf8")
        sql = re.search('static let '+name+' = """(.*?)"""',src,re.S)[1]
        return self.db.execute(sql,params)

    def test_invalidate_once(self):
        for count in (1,0):
            self.assertEqual(self.run_sql("invalidate",card="a").rowcount,count)
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute("INSERT INTO first_attempt VALUES('q','a','2026-01-01',1,'UTC','x',1,1,'2026-01-02',1)")

    def test_preserve_shared(self):
        for card,count in (("a",0),("b",1)):
            self.db.execute("DELETE FROM learning_card WHERE id=?", (card,))
            self.assertEqual(self.run_sql("purge",oid="x").rowcount,count)
        self.assertEqual(self.db.execute("SELECT fresh_used FROM day_ledger").fetchone(),(1,))

    def test_guard_stale(self):
        for count in (1,0):
            self.assertEqual(self.run_sql("pause",card="a",revision=1,paused=1).rowcount,count)

if __name__ == "__main__":
    unittest.main()
