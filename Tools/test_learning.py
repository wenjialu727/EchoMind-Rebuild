"""Exercise production reading/collection statements on disk."""
import re
import sqlite3
import unittest
from pathlib import Path
import test_storage


class Learning(unittest.TestCase):
    setUp = test_storage.Storage.setUp

    def sql(self,key,**updates):
        path = Path(__file__).resolve().parents[1]/'iOS/App/LearningStore.swift'
        statements=dict(re.findall(r'let (\w+) = """\s*(.*?)\s*"""',path.read_text("utf8"),re.S))
        args=dict(mid='m',version=1,rev=1,anchor=0,now=12,card='a',oid='o',start=0,length=4,
                  surface='bank',sentence='bank bank.',line=0,op='op',state='active')
        args.update(updates)
        return self.db.execute(statements[key],args)

    def seed(self):
        with self.db:
            self.db.execute("""INSERT INTO material(id,kind,source,title,current_no,state,created_at,updated_at)
                             VALUES ('m','reading','text','River',1,'active',1,1)""")
            self.db.execute("INSERT INTO material_version VALUES ('m',1,'bank bank.','x',1)")
            for card in ['a','b']:
                self.db.execute("""INSERT INTO learning_card(id,kind,display_word,search_key,meaning,created_at,last_saved_at)
                                 VALUES (?,'personal','bank','bank','shore',1,1)""",(card,))

    def test_listening_checkpoint(self):
        self.seed()
        self.assertEqual(self.sql("playback",anchor=650).rowcount,0)
        self.db.execute("UPDATE material SET kind='listening',source='sample',sample_key='A01',audio_key='A01-v1' WHERE id='m'")
        self.assertEqual(self.sql("playback",anchor=650).rowcount,1)
        self.assertEqual(self.sql("playback",anchor=700).rowcount,0)
        self.assertEqual(self.db.execute("SELECT play_ms,anchor_u16 FROM material").fetchone(),(650,None))

    def test_anchor(self):
        self.seed()
        with self.db:
            self.assertEqual(self.sql("checkpoint",anchor=5).rowcount,1)
            self.assertEqual(self.sql("checkpoint",anchor=0).rowcount,0)
            self.assertEqual(self.sql("checkpoint",rev=2,version=2).rowcount,0)
            self.assertEqual(self.sql("changeState",rev=2,state="done").rowcount,1)
            self.assertEqual(self.sql("checkpoint",rev=3).rowcount,0)
            self.assertEqual(self.sql("changeState",rev=3,state="active").rowcount,1)
        self.assertEqual(self.db.execute("SELECT anchor_u16,state FROM material").fetchone(),(5,"active"))
        self.assertEqual(self.db.execute("SELECT count(*) FROM day_ledger").fetchone(),(0,))

    def test_word_links(self):
        self.seed()
        with self.db:
            self.sql("occurrence")
            self.assertEqual(self.sql("link").rowcount,1)
            self.assertEqual(self.sql("link").rowcount,0)
            self.assertEqual(self.sql("link",card="b").rowcount,1)
            self.sql("occurrence",oid="next",start=5)
            self.sql("link",oid="next")
            self.sql("collectReceipt")
        self.assertEqual(self.sql("replay").fetchone()[0],"a")
        self.assertEqual(len(self.sql("sources").fetchall()),2)
        self.assertEqual(len(self.sql("sources",card="b").fetchall()),1)
        self.assertEqual(self.db.execute("PRAGMA foreign_key_check").fetchall(),[])

    def test_snapshot(self):
        self.seed()
        with self.db:
            self.sql("occurrence",start=5)
            self.sql("link")
            self.db.execute("INSERT INTO material_version VALUES ('m',2,'bank changed.','y',2)")
            self.db.execute("UPDATE material SET current_no=2")
        self.assertEqual(self.sql("original").fetchone()[0],"bank bank.")
        with self.db:
            self.db.execute("UPDATE occurrence SET live_id=NULL,live_no=NULL,deleted_title='River'")
            self.db.execute("DELETE FROM material")
        self.assertIsNone(self.sql("original").fetchone())
        self.assertEqual(len(self.sql("sources").fetchall()),1)

    def test_atomic(self):
        self.seed()
        with self.assertRaises(sqlite3.IntegrityError), self.db:
            self.sql("occurrence")
            self.sql("link")
            self.sql("collectReceipt")
            self.sql("collectReceipt")
        for name in ["card_context","operation_receipt","occurrence"]:
            self.assertEqual(self.db.execute("SELECT count(*) FROM "+name).fetchone(),(0,))


if __name__ == "__main__":
    unittest.main()
