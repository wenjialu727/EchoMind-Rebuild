"""S20 + S30 SQL contracts on file-backed SQLite."""
import re
import sqlite3
import unittest
from pathlib import Path
import test_storage


class MaterialContracts(unittest.TestCase):
    setUp = test_storage.Storage.setUp

    def sql(self, name, **values):
        folder = Path(__file__).resolve().parents[1]/"iOS/App"
        sql = {k:v for src in folder.glob("*.swift")
               for k,v in re.findall(r'let (\w+) = """\s*(.*?)\s*"""',src.read_text("utf8"),re.S)}
        params = dict(id="d",rev=1,title="Name",body="Hi",aid="asset",transform="{}",mid="m",
                      now=1,version=1,anchor=2,active=1,digest="x",op="remove")
        params.update(values)
        return self.db.execute(sql[name],params)

    def photo(self):
        with self.db:
            self.db.execute("INSERT INTO asset VALUES ('asset','staged','source',1,1)")
            self.sql("insertPhotoDraft")

    def material(self):
        self.photo()
        with self.db:
            self.sql("insertPhotoMaterial")
            self.sql("insertVersion")
            self.sql("recordImport")
            self.sql("removePhotoDraft")
            self.db.execute("INSERT INTO occurrence VALUES ('o','m',1,'m',1,'reading',NULL,'Hi',0,0,2,'Hi',1)")

    def test_photo_conflict(self):
        self.photo()
        with self.db:
            self.assertEqual(self.sql("updatePhotoDraft",body="keep").rowcount,1)
            self.assertEqual(self.sql("updatePhotoDraft",body="late").rowcount,0)
            self.assertEqual(self.sql("removePhotoDraft").rowcount,0)
            self.assertEqual(self.sql("retireAsset").rowcount,0)
        self.assertEqual(self.db.execute("SELECT body FROM draft").fetchone(),("keep",))

    def test_revision_compare_and_swap(self):
        self.material()
        with self.db:
            self.db.execute("INSERT INTO material_version VALUES ('m',2,'New','x',2)")
            self.assertEqual(self.sql("switchVersion").rowcount,1)
            self.assertEqual(self.sql("switchVersion").rowcount,0)
            self.assertEqual(self.sql("removeMaterial").rowcount,0)
            self.assertEqual(self.sql("retireAsset").rowcount,0)
        self.assertEqual(self.db.execute("SELECT current_no,revision FROM material").fetchone(),(2,2))
        self.assertEqual(self.db.execute("SELECT live_no FROM occurrence").fetchone(),(1,))

    def test_atomic_material_delete(self):
        self.material()
        self.db.execute("CREATE TRIGGER error BEFORE DELETE ON material BEGIN SELECT RAISE(ABORT,'fault'); END")
        with self.assertRaises(sqlite3.IntegrityError), self.db:
            self.sql("detachOrigins")
            self.sql("purgeMaterialReceipt")
            self.sql("removeMaterial")
        self.assertEqual(self.db.execute("SELECT material_id,result_no FROM operation_receipt").fetchone(),("m",1))
        self.assertEqual(self.db.execute("SELECT live_id FROM occurrence").fetchone(),("m",))
        with self.db:
            self.db.execute("DROP TRIGGER error")
            self.sql("detachOrigins")
            self.sql("purgeMaterialReceipt")
            self.sql("removeMaterial")
            self.sql("retireAsset")
        self.assertEqual(self.db.execute("SELECT material_id,result_no FROM operation_receipt").fetchone(),(None,None))
        self.assertEqual(self.db.execute("SELECT state FROM asset").fetchone(),("pending_delete",))
        self.assertEqual(self.db.execute("SELECT live_id,deleted_title,sentence FROM occurrence").fetchone(),(None,"Name","Hi"))
        self.assertEqual(self.db.execute("SELECT count(*) FROM material_version").fetchone(),(0,))
        self.assertEqual(self.db.execute("PRAGMA foreign_key_check").fetchall(),[])


if __name__=="__main__":
    unittest.main()
