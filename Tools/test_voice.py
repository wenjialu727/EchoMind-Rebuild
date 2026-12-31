"""Exercise the production audio upgrade on an existing user store."""
from pathlib import Path
import sqlite3
import unittest
from test_storage import Storage, SCHEMA


class VoiceUpgrade(unittest.TestCase):
    setUp = Storage.setUp

    def upgrade(self, fail=False):
        sql = SCHEMA.with_name("002_voice.sql").read_text(encoding="utf8")
        db = self.db
        db.execute('PRAGMA foreign_keys=OFF')
        try:
            db.executescript("BEGIN IMMEDIATE;\n"+sql)
            self.assertFalse(db.execute("PRAGMA foreign_key_check").fetchall())
            if fail:
                raise RuntimeError("interrupt")
            db.commit()
        finally:
            db.rollback()
            db.execute('PRAGMA foreign_keys=ON')

    def test_preserve_and_rollback(self):
        db = self.db
        with db:
            db.execute("INSERT INTO material(id,kind,source,title,current_no,state,created_at,updated_at) VALUES ('m','reading','text','text',1,'active',1,1)")
            db.execute("INSERT INTO material_version VALUES ('m',1,'bank','x',1)")
            db.execute("INSERT INTO occurrence VALUES ('o','m',1,'m',1,'reading',NULL,'bank',0,0,4,'bank',1)")
        with self.assertRaises(RuntimeError):
            self.upgrade(True)
        self.assertEqual(0,db.execute("SELECT count(*) FROM sqlite_master WHERE name='voice_asset'").fetchone()[0])
        self.upgrade()
        self.assertEqual([('bank','m')],db.execute("SELECT sentence,live_id FROM occurrence").fetchall())
        self.assertEqual("active",db.execute("SELECT state FROM material").fetchone()[0])
        self.assertTrue(db.execute("PRAGMA foreign_keys").fetchone()[0])

    def test_audio_cascade_without_losing_snapshot(self):
        self.upgrade()
        db=self.db
        with db:
            db.execute("""INSERT INTO material(id,kind,source,title,current_no,state,audio_key,play_ms,created_at,updated_at)
                          VALUES ('a','listening','recording','Title',1,'active','voice:700:a',0,1,1)""")
            db.execute("INSERT INTO material_version VALUES ('a',1,'bank','x',1)")
            db.execute("INSERT INTO voice_asset(material_id,version,duration_ms,media,lines,digest) VALUES ('a',1,700,x'01',x'02',?)",('a'*64,))
            db.execute("INSERT INTO occurrence VALUES ('o','a',1,'a',1,'listening',NULL,'bank',0,0,4,'bank',1)")
        with self.assertRaises(sqlite3.IntegrityError),db:
            db.execute("UPDATE voice_asset SET media=x'03'")
        with db:
            db.execute("UPDATE occurrence SET live_id=NULL,live_no=NULL,deleted_title='Title'")
            db.execute("DELETE FROM material WHERE id='a'")
        self.assertEqual(db.execute("SELECT * FROM voice_asset").fetchall(),[])
        self.assertEqual(db.execute("SELECT sentence,live_id FROM occurrence").fetchall(),[("bank",None)])
        self.assertFalse(db.execute("PRAGMA foreign_key_check").fetchall())

    def test_native_entry_points(self):
        root = SCHEMA.parents[1] / 'iOS'
        settings=(root/'project.yml').read_text(encoding="utf8")
        for token in ('NSMicrophoneUsageDescription','NSSpeechRecognitionUsageDescription','002_voice.sql'):
            self.assertIn(token,settings)
        def content(n):
            return (root/'App'/(n+'.swift')).read_text(encoding="utf8")
        for token in ('requiresOnDeviceRecognition = true','supportsOnDeviceRecognition','SFSpeechURLRecognitionRequest','AVAudioRecorder'):
            self.assertIn(token,content('VoiceCapture'))
        for page in ('WordPages','ReviewScreen'):
            self.assertIn("VoiceReplay",content(page))
        self.assertIn("VoiceImport",content("EchoMindApp"))
        self.assertIn("timeline",content("StudyReader"))
