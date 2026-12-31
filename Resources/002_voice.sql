CREATE TABLE expanded_material(
 id TEXT PRIMARY KEY NOT NULL, kind TEXT NOT NULL CHECK(kind IN ('reading','listening')),
 source TEXT NOT NULL CHECK(source IN ('text','image','sample','recording','audio')), sample_key TEXT,
 title TEXT NOT NULL CHECK(length(trim(title))>0),
 current_no INTEGER NOT NULL CHECK(current_no>0), asset_id TEXT REFERENCES asset ON DELETE RESTRICT,
 image_transform TEXT, audio_key TEXT, state TEXT NOT NULL CHECK(state IN ('new','active','done')),
 anchor_u16 INTEGER CHECK(anchor_u16>=0), play_ms INTEGER CHECK(play_ms>=0), last_opened_at INTEGER,
 revision INTEGER NOT NULL DEFAULT 1 CHECK(revision>0), created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
 CHECK((source='sample')=(sample_key IS NOT NULL)), CHECK((source='image')=(asset_id IS NOT NULL)),
 CHECK(source='image' OR image_transform IS NULL),
 CHECK((kind='reading' AND source IN ('text','image','sample') AND play_ms IS NULL AND audio_key IS NULL)
    OR (kind='listening' AND source IN ('sample','audio','recording') AND audio_key IS NOT NULL AND anchor_u16 IS NULL)),
 FOREIGN KEY(id,current_no) REFERENCES material_version(material_id,no) DEFERRABLE INITIALLY DEFERRED
);
INSERT INTO expanded_material SELECT * FROM material;
DROP TABLE material;
ALTER TABLE expanded_material RENAME TO material;
CREATE UNIQUE INDEX one_sample ON material(sample_key) WHERE sample_key IS NOT NULL;
CREATE UNIQUE INDEX one_image ON material(asset_id) WHERE asset_id IS NOT NULL;
CREATE INDEX recent ON material(state,last_opened_at DESC,id);
CREATE INDEX library ON material(kind,created_at DESC,id);
CREATE TABLE voice_asset(
 material_id TEXT PRIMARY KEY NOT NULL,
 version INTEGER NOT NULL CHECK(version>0),
 duration_ms INTEGER NOT NULL CHECK(duration_ms BETWEEN 1 AND 60000),
 media BLOB NOT NULL CHECK(length(media) BETWEEN 1 AND 20971520),
 lines BLOB NOT NULL CHECK(length(lines)>0),
 digest TEXT NOT NULL UNIQUE CHECK(length(digest)=64),
 FOREIGN KEY(material_id,version) REFERENCES material_version(material_id,no) ON DELETE CASCADE
);
CREATE TRIGGER voice_kind BEFORE INSERT ON voice_asset WHEN NOT EXISTS (
 SELECT 1 FROM material WHERE id=NEW.material_id AND current_no=NEW.version
 AND kind='listening' AND source IN ('recording','audio')
 AND audio_key='voice:'||NEW.duration_ms||':'||NEW.material_id
) BEGIN SELECT RAISE(ABORT,'invalid audio reference'); END;
CREATE TRIGGER voice_frozen BEFORE UPDATE ON voice_asset BEGIN
 SELECT RAISE(ABORT,'immutable voice');
END;
