"""Run the shipped migration in actual SQLite files on Windows and macOS."""
import sqlite3
import tempfile
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
from threading import Barrier
import unittest

SCHEMA = Path(__file__).resolve().parents[1] / "Resources/001_initial.sql"


def connect(path):
    db = sqlite3.connect(path, timeout=5)
    db.execute("PRAGMA foreign_keys=ON")
    return db


class Storage(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name) / "user.sqlite"
        self.db = connect(self.path)
        self.addCleanup(self.db.close)
        if SCHEMA.exists():
            self.db.executescript("BEGIN IMMEDIATE;\n" + SCHEMA.read_text(encoding="utf8") + "\nCOMMIT;")
        self.assertEqual(self.db.execute("SELECT count(*) FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'").fetchone()[0], 14)

    def test_crash_rollback(self):
        db = self.db
        db.execute("INSERT INTO day_ledger(day) VALUES ('2027-01-01')")
        db.commit()
        db.execute("BEGIN IMMEDIATE")
        db.execute("ALTER TABLE day_ledger ADD COLUMN staged INTEGER")
        db.execute("DELETE FROM day_ledger")
        db.close()  # connection dies before migration commit
        other = connect(self.path)
        self.addCleanup(other.close)
        self.assertEqual(other.execute("SELECT * FROM day_ledger").fetchall(), [('2027-01-01',0,0,0,0,0,0)])
        self.assertEqual(other.execute("PRAGMA integrity_check").fetchone(), ("ok",))

    def test_version_and_snapshot(self):
        db = self.db
        insert = """INSERT INTO material(id,kind,source,title,current_no,state,created_at,updated_at)
                    VALUES ('m','reading','text','text',1,'new',1,1)"""
        with self.assertRaises(sqlite3.IntegrityError), db:
            db.execute(insert)
        self.assertEqual(db.execute("SELECT count(*) FROM material").fetchone()[0], 0)
        with db:
            db.execute(insert)
            db.execute("INSERT INTO material_version VALUES ('m',1,'bank','x',1)")
            db.execute("""INSERT INTO occurrence VALUES ('o','m',1,'m',1,'reading',NULL,'bank',0,0,4,'bank',1)""")
        for sql in ["UPDATE material_version SET body='changed'", "DELETE FROM material",
                    "UPDATE occurrence SET live_no=NULL", "UPDATE occurrence SET word_start=1"]:
            with self.assertRaises(sqlite3.IntegrityError), db:
                db.execute(sql)
        with db:
            db.execute("UPDATE occurrence SET live_id=NULL,live_no=NULL,deleted_title='text'")
            db.execute("DELETE FROM material")
        self.assertEqual(db.execute("SELECT sentence,live_id FROM occurrence").fetchone(), ("bank", None))
        self.assertEqual(db.execute("PRAGMA foreign_key_check").fetchall(), [])

    def test_card_constraints(self):
        db = self.db
        cmd = """INSERT INTO learning_card(id,kind,namespace,lemma_key,sense_key,lex_release,display_word,search_key,meaning,created_at,last_saved_at)
                 VALUES (?,'dictionary','wn','bank',?,'3','bank','bank','shore',1,1)"""
        db.execute(cmd, ('a','river'))
        db.commit()
        for bad in [None,'','river']:
            with self.assertRaises(sqlite3.IntegrityError), db:
                db.execute(cmd, ('b',bad))
        with self.assertRaises(sqlite3.IntegrityError), db:
            db.execute("UPDATE learning_card SET level=1")
        db.execute(cmd, ('b','finance'))

    def test_settlement_is_atomic(self):
        db = self.db
        with db:
            db.execute("""INSERT INTO learning_card(id,kind,namespace,lemma_key,sense_key,lex_release,display_word,search_key,meaning,created_at,last_saved_at)
                VALUES ('a','dictionary','wn','bank','river','3','bank','bank','shore',1,1)""")
            db.execute("INSERT INTO day_ledger(day) VALUES ('2027-01-01')")
            for q in ['one','two','old']:
                db.execute("""INSERT INTO review_question VALUES (?,'a',NULL,'2027-01-01',1,'UTC','fresh',
                              'recall','bank','shore',NULL,NULL,1,?)""", (q,int(q=='old')))
        def settle(q):
            with db:
                db.execute("UPDATE day_ledger SET completed=completed+1,fresh_used=fresh_used+1")
                db.execute("""INSERT INTO first_attempt VALUES (?,'a','2027-01-01',2,'UTC','yes',1,1,'2027-01-02',1)""",(q,))
        with self.assertRaises(sqlite3.IntegrityError):
            settle('old')
        settle('one')
        for q in ['one','two']:
            with self.assertRaises(sqlite3.IntegrityError):
                settle(q)
        self.assertEqual(db.execute("SELECT completed,fresh_used FROM day_ledger").fetchone(), (1,1))

    def test_last_slot_concurrent(self):
        db = self.db
        with db:
            db.execute("INSERT INTO day_ledger(day,completed,fresh_used) VALUES ('2027-01-01',4,4)")
        gate = Barrier(2)
        def compete(_):
            con = connect(self.path)
            try:
                gate.wait(timeout=5)
                with con:
                    con.execute("BEGIN IMMEDIATE")
                    return con.execute("UPDATE day_ledger SET completed=completed+1,fresh_used=fresh_used+1 WHERE fresh_used<5").rowcount
            finally:
                con.close()
        with ThreadPoolExecutor(2) as pool:
            self.assertEqual(sorted(pool.map(compete, range(2))), [0,1])
        self.assertEqual(db.execute("SELECT completed,fresh_used FROM day_ledger").fetchone(), (5,5))
        with self.assertRaises(sqlite3.IntegrityError), db:
            db.execute("UPDATE day_ledger SET fresh_used=6,completed=6")


if __name__ == "__main__":
    unittest.main()
