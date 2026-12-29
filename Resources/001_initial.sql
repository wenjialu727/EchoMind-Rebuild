-- User data only. 001_initial is committed by GRDB's migrator.
CREATE TABLE asset(
 id TEXT PRIMARY KEY NOT NULL, state TEXT NOT NULL CHECK(state IN ('staged','ready','pending_delete')),
 relative_path TEXT NOT NULL UNIQUE CHECK(length(relative_path)>0),
 byte_count INTEGER NOT NULL CHECK(byte_count>0), created_at INTEGER NOT NULL
);
CREATE INDEX asset_cleanup ON asset(state,created_at);
CREATE TABLE draft(
 slot INTEGER PRIMARY KEY CHECK(slot=1), id TEXT NOT NULL UNIQUE,
 revision INTEGER NOT NULL DEFAULT 1 CHECK(revision>0),
 kind TEXT NOT NULL CHECK(kind IN ('text','image')), title TEXT NOT NULL, body TEXT NOT NULL,
 asset_id TEXT REFERENCES asset ON DELETE RESTRICT, image_transform TEXT, updated_at INTEGER NOT NULL,
 CHECK((kind='image')=(asset_id IS NOT NULL)),
 CHECK(kind='image' OR image_transform IS NULL)
);
CREATE INDEX draft_asset ON draft(asset_id);
CREATE TABLE material(
 id TEXT PRIMARY KEY NOT NULL, kind TEXT NOT NULL CHECK(kind IN ('reading','listening')),
 source TEXT NOT NULL CHECK(source IN ('text','image','sample')), sample_key TEXT,
 title TEXT NOT NULL CHECK(length(trim(title))>0),
 current_no INTEGER NOT NULL CHECK(current_no>0), asset_id TEXT REFERENCES asset ON DELETE RESTRICT,
 image_transform TEXT, audio_key TEXT, state TEXT NOT NULL CHECK(state IN ('new','active','done')),
 anchor_u16 INTEGER CHECK(anchor_u16>=0), play_ms INTEGER CHECK(play_ms>=0), last_opened_at INTEGER,
 revision INTEGER NOT NULL DEFAULT 1 CHECK(revision>0), created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
 CHECK((source='sample')=(sample_key IS NOT NULL)), CHECK((source='image')=(asset_id IS NOT NULL)),
 CHECK(source='image' OR image_transform IS NULL),
 CHECK((kind='reading' AND play_ms IS NULL AND audio_key IS NULL)
    OR (kind='listening' AND source='sample' AND audio_key IS NOT NULL AND anchor_u16 IS NULL)),
 FOREIGN KEY(id,current_no) REFERENCES material_version(material_id,no) DEFERRABLE INITIALLY DEFERRED
);
CREATE UNIQUE INDEX one_sample ON material(sample_key) WHERE sample_key IS NOT NULL;
CREATE UNIQUE INDEX one_image ON material(asset_id) WHERE asset_id IS NOT NULL;
CREATE INDEX recent ON material(state,last_opened_at DESC,id);
CREATE INDEX library ON material(kind,created_at DESC,id);
CREATE TABLE material_version(
 material_id TEXT NOT NULL REFERENCES material ON DELETE CASCADE, no INTEGER NOT NULL CHECK(no>=1),
 body TEXT NOT NULL CHECK(body GLOB '*[a-zA-Z]*'), match_digest TEXT NOT NULL,
 created_at INTEGER NOT NULL, PRIMARY KEY(material_id,no)
);
CREATE INDEX duplicate_body ON material_version(match_digest,material_id,no);
CREATE TRIGGER frozen_body BEFORE UPDATE ON material_version BEGIN
 SELECT RAISE(ABORT,'immutable body');
END;
CREATE TABLE learning_card(
 id TEXT PRIMARY KEY NOT NULL, kind TEXT NOT NULL CHECK(kind IN ('dictionary','personal')),
 namespace TEXT, lemma_key TEXT, sense_key TEXT, lex_release TEXT,
 display_word TEXT NOT NULL, search_key TEXT NOT NULL, pos TEXT,
 meaning TEXT NOT NULL CHECK(length(trim(meaning))>0), gloss_en TEXT,
 paused INTEGER NOT NULL DEFAULT 0 CHECK(paused IN (0,1)),
 level INTEGER NOT NULL DEFAULT 0 CHECK(level BETWEEN 0 AND 5),
 due_day TEXT, last_day TEXT, rotation INTEGER NOT NULL DEFAULT 0,
 revision INTEGER NOT NULL DEFAULT 1 CHECK(revision>0),
 created_at INTEGER NOT NULL, last_saved_at INTEGER NOT NULL,
 CHECK((kind='personal' AND namespace IS NULL AND lemma_key IS NULL AND sense_key IS NULL AND lex_release IS NULL)
  OR (kind='dictionary' AND coalesce(length(trim(namespace)),0)>0 AND coalesce(length(trim(lemma_key)),0)>0
      AND coalesce(length(trim(sense_key)),0)>0 AND coalesce(length(trim(lex_release)),0)>0)),
 CHECK((last_day IS NULL AND due_day IS NULL AND level=0 AND rotation=0)
   OR (last_day IS NOT NULL AND due_day IS NOT NULL AND due_day>last_day AND rotation>0))
);
CREATE UNIQUE INDEX one_sense ON learning_card(namespace,lemma_key,sense_key) WHERE kind='dictionary';
CREATE INDEX schedule ON learning_card(paused,due_day,created_at,id);
CREATE INDEX vocabulary ON learning_card(last_saved_at DESC,id);
CREATE TABLE occurrence(
 id TEXT PRIMARY KEY NOT NULL, origin_id TEXT NOT NULL, version_no INTEGER NOT NULL CHECK(version_no>0),
 live_id TEXT, live_no INTEGER, source_kind TEXT NOT NULL CHECK(source_kind IN ('reading','listening')),
 deleted_title TEXT, sentence TEXT NOT NULL, sentence_start INTEGER NOT NULL CHECK(sentence_start>=0),
 word_start INTEGER NOT NULL CHECK(word_start>=sentence_start), word_length INTEGER NOT NULL CHECK(word_length>0),
 surface TEXT NOT NULL CHECK(length(surface)>0), created_at INTEGER NOT NULL,
 UNIQUE(origin_id,version_no,word_start,word_length),
 FOREIGN KEY(live_id,live_no) REFERENCES material_version(material_id,no) ON DELETE SET NULL,
 CHECK((live_id IS NOT NULL AND live_no IS NOT NULL AND live_id=origin_id AND live_no=version_no AND deleted_title IS NULL)
    OR (live_id IS NULL AND live_no IS NULL AND deleted_title IS NOT NULL AND length(trim(deleted_title))>0))
);
CREATE INDEX live_source ON occurrence(live_id,live_no);
CREATE TRIGGER frozen_location BEFORE UPDATE OF id,origin_id,version_no,source_kind,sentence,sentence_start,word_start,word_length,surface,created_at ON occurrence BEGIN
 SELECT RAISE(ABORT,'immutable context');
END;
CREATE TRIGGER no_relink BEFORE UPDATE ON occurrence WHEN OLD.live_id IS NULL BEGIN
 SELECT RAISE(ABORT,'detached context');
END;
CREATE TABLE card_context(
 card_id TEXT NOT NULL REFERENCES learning_card ON DELETE CASCADE,
 occurrence_id TEXT NOT NULL REFERENCES occurrence ON DELETE RESTRICT, added_at INTEGER NOT NULL,
 PRIMARY KEY(card_id,occurrence_id)
);
CREATE INDEX context_reverse ON card_context(occurrence_id,card_id);
CREATE INDEX context_time ON card_context(card_id,added_at DESC,occurrence_id DESC);
CREATE TABLE review_question(
 id TEXT PRIMARY KEY NOT NULL, card_id TEXT NOT NULL REFERENCES learning_card ON DELETE CASCADE,
 occurrence_id TEXT REFERENCES occurrence ON DELETE RESTRICT, issued_day TEXT NOT NULL,
 issued_at INTEGER NOT NULL, zone TEXT NOT NULL, category TEXT NOT NULL CHECK(category IN ('fresh','due')),
 mode TEXT NOT NULL CHECK(mode IN ('choice','recall')), word TEXT NOT NULL, meaning TEXT NOT NULL,
 options TEXT, correct_key TEXT, rule_version INTEGER NOT NULL CHECK(rule_version>0),
 invalidated INTEGER NOT NULL DEFAULT 0 CHECK(invalidated IN (0,1)),
 UNIQUE(id,card_id,issued_day),
 CHECK((mode='choice' AND occurrence_id IS NOT NULL AND options IS NOT NULL AND correct_key IS NOT NULL)
  OR (mode='recall' AND options IS NULL AND correct_key IS NULL))
);
CREATE INDEX question_day ON review_question(card_id,issued_day);
CREATE INDEX question_context ON review_question(occurrence_id);
CREATE TRIGGER frozen_question BEFORE UPDATE OF id,card_id,occurrence_id,issued_day,issued_at,zone,category,mode,word,meaning,options,correct_key,rule_version ON review_question BEGIN
 SELECT RAISE(ABORT,'immutable question');
END;
CREATE TRIGGER never_revalidate BEFORE UPDATE ON review_question WHEN OLD.invalidated=1 BEGIN
 SELECT RAISE(ABORT,'invalidated question');
END;
CREATE TABLE study_session(
 slot INTEGER PRIMARY KEY CHECK(slot=1), id TEXT NOT NULL UNIQUE,
 question_id TEXT NOT NULL UNIQUE REFERENCES review_question ON DELETE CASCADE,
 phase TEXT NOT NULL CHECK(phase IN ('first','correction')),
 stage TEXT NOT NULL CHECK(stage IN ('answering','revealed','feedback')),
 selected_key TEXT, entry TEXT NOT NULL CHECK(entry IN ('today','review')),
 return_to TEXT NOT NULL CHECK(return_to IN ('feedback','result','root')),
 revision INTEGER NOT NULL DEFAULT 1 CHECK(revision>0), updated_at INTEGER NOT NULL
);
CREATE TABLE first_attempt(
 question_id TEXT PRIMARY KEY NOT NULL, card_id TEXT NOT NULL, day TEXT NOT NULL,
 answered_at INTEGER NOT NULL, zone TEXT NOT NULL, answer TEXT NOT NULL,
 correct INTEGER NOT NULL CHECK(correct IN (0,1)), level_after INTEGER NOT NULL CHECK(level_after BETWEEN 0 AND 5),
 due_after TEXT NOT NULL CHECK(due_after>day), schedule_version INTEGER NOT NULL CHECK(schedule_version>0),
 UNIQUE(card_id,day),
 FOREIGN KEY(question_id,card_id,day) REFERENCES review_question(id,card_id,issued_day) ON DELETE CASCADE
);
CREATE TRIGGER reject_invalidated_attempt BEFORE INSERT ON first_attempt
WHEN EXISTS(SELECT 1 FROM review_question WHERE id=NEW.question_id AND invalidated=1) BEGIN
 SELECT RAISE(ABORT,'invalidated question');
END;
CREATE INDEX attempts_by_day ON first_attempt(day,correct,answered_at,question_id);
CREATE TABLE correction(
 question_id TEXT PRIMARY KEY NOT NULL REFERENCES first_attempt ON DELETE CASCADE,
 answer TEXT NOT NULL, correct INTEGER NOT NULL CHECK(correct IN (0,1)), answered_at INTEGER NOT NULL, zone TEXT NOT NULL
);
CREATE TABLE day_ledger(
 day TEXT PRIMARY KEY NOT NULL, completed INTEGER NOT NULL DEFAULT 0 CHECK(completed>=0),
 fresh_used INTEGER NOT NULL DEFAULT 0 CHECK(fresh_used BETWEEN 0 AND 5 AND fresh_used<=completed),
 first_correct INTEGER NOT NULL DEFAULT 0 CHECK(first_correct BETWEEN 0 AND completed),
 self_rated INTEGER NOT NULL DEFAULT 0 CHECK(self_rated BETWEEN 0 AND completed),
 corrected INTEGER NOT NULL DEFAULT 0 CHECK(corrected BETWEEN 0 AND completed-first_correct),
 correction_ok INTEGER NOT NULL DEFAULT 0 CHECK(correction_ok BETWEEN 0 AND corrected)
);
CREATE TABLE consent(
 task TEXT PRIMARY KEY NOT NULL CHECK(task='disambiguation'), notice_version TEXT NOT NULL,
 decision TEXT NOT NULL CHECK(decision IN ('granted','revoked')),
 generation INTEGER NOT NULL CHECK(generation>=1), updated_at INTEGER NOT NULL
);
CREATE TABLE operation_receipt(
 operation_id TEXT PRIMARY KEY NOT NULL,
 kind TEXT NOT NULL CHECK(kind IN ('import','revise','collect','move','delete_material','delete_card')),
 material_id TEXT REFERENCES material ON DELETE SET NULL, card_id TEXT REFERENCES learning_card ON DELETE SET NULL,
 second_card_id TEXT REFERENCES learning_card ON DELETE SET NULL,
 result_no INTEGER CHECK(result_no>=1), committed_at INTEGER NOT NULL
);
CREATE INDEX receipt_material ON operation_receipt(material_id);
CREATE INDEX receipt_card ON operation_receipt(card_id);
CREATE INDEX receipt_other ON operation_receipt(second_card_id);
