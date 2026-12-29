"""Build the read-only WordNet 3.0 + COW package; no runtime downloads."""
import argparse
from collections import defaultdict
import hashlib
import json
from pathlib import Path
import sqlite3
import tarfile
import tempfile
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "Resources/Generated"
COW = "406bf83b3c507a3d1f26e88252d5d66893fd36bf"
WN_HASH = "640db279c949a88f61f851dd54ebbb22d003f8b90b85267042ef85a3781d3a52"
COW_HASH = "379fd2e41d3e1395f9f27cf23a39c6181849ffb4020c14a07ed2a4d4dd651122"
BUILD = "wn30-cow406bf83-v1"
SCHEMA = """
PRAGMA foreign_keys=ON;
CREATE TABLE lex_meta(namespace TEXT PRIMARY KEY NOT NULL, release TEXT NOT NULL,
 format_version INTEGER NOT NULL,license_ref TEXT NOT NULL,source_digest TEXT NOT NULL,build_id TEXT NOT NULL);
CREATE TABLE lex_sense(namespace TEXT NOT NULL REFERENCES lex_meta,lemma_key TEXT NOT NULL,
 sense_key TEXT NOT NULL,lemma TEXT NOT NULL,pos TEXT NOT NULL,gloss_en TEXT NOT NULL,
 source_ref TEXT NOT NULL, PRIMARY KEY(namespace,lemma_key,sense_key)) WITHOUT ROWID;
CREATE TABLE lex_form(form_key TEXT NOT NULL,namespace TEXT NOT NULL,lemma_key TEXT NOT NULL,
 sense_key TEXT NOT NULL,PRIMARY KEY(form_key,namespace,lemma_key,sense_key),
 FOREIGN KEY(namespace,lemma_key,sense_key) REFERENCES lex_sense) WITHOUT ROWID;
CREATE TABLE lex_translation(namespace TEXT NOT NULL,lemma_key TEXT NOT NULL,sense_key TEXT NOT NULL,
 zh TEXT NOT NULL CHECK(length(zh)>0),source_ref TEXT NOT NULL,ordinal INTEGER NOT NULL,
 PRIMARY KEY(namespace,lemma_key,sense_key,zh),
 FOREIGN KEY(namespace,lemma_key,sense_key) REFERENCES lex_sense) WITHOUT ROWID;
CREATE TABLE lex_exception(form_key TEXT NOT NULL,pos TEXT NOT NULL,base_key TEXT NOT NULL,
 PRIMARY KEY(form_key,pos,base_key)) WITHOUT ROWID;
"""


def acquire(path, digest, urls, fetch):
    if not path.is_file() and fetch:
        for url in urls:
            try:
                with urllib.request.urlopen(url, timeout=45) as stream:
                    data = stream.read(16_000_000)
                if hashlib.sha256(data).hexdigest() == digest:
                    path.write_bytes(data)
                    break
            except OSError:
                continue
    if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        raise ValueError(f"Missing or changed input: {path.name}")


def populate(db, tar, tab):
    db.executescript(SCHEMA)
    db.execute("INSERT INTO lex_meta VALUES ('wn','3.0',1,?,?,?)",
               ("WordNet-3.0-LICENSE.txt|COW-LICENSE.txt", WN_HASH + ":" + COW_HASH, BUILD))

    def lines(name):
        return tar.extractfile("WordNet-3.0/dict/" + name).read().decode('latin1').splitlines()

    chinese = defaultdict(dict)
    for row in tab.read_text(encoding='utf8').splitlines():
        if row.startswith('#'):
            continue
        syn, relation, zh = row.split('\t')
        if relation == "cmn:lemma" and zh.strip():
            chinese[syn][zh.strip()] = None

    gloss, exceptions = {}, set()
    for pos, name in zip("nvar", ("noun", "verb", "adj", "adv")):
        for line in lines("data." + name):
            if line[:8].isdigit():
                gloss[line[:8] + "-" + pos] = line.split("|",1)[1].strip()
        for line in lines(name + ".exc"):
            form, *bases = line.split()
            exceptions.update((form.lower(),pos,b.lower()) for b in bases)

    frequency, valid = {}, set()
    for line in lines("index.sense"):
        key, offset, _, count = line.split()
        lemma, info = key.rsplit('%',1)
        pos = " nvara"[int(info[0])]
        ref = offset + "-" + pos
        norm = lemma.lower()
        valid.add((norm,pos))
        if int(count):
            frequency[key] = int(count)
        db.execute("INSERT INTO lex_sense VALUES ('wn',?,?,?,?,?,?)",
                   (norm,key,lemma.replace('_',' '),pos,gloss[ref],ref))
        db.execute("INSERT INTO lex_form VALUES (?,'wn',?,?)",(norm,norm,key))
        for i, zh in enumerate(chinese.get(ref, ())):
            db.execute("INSERT INTO lex_translation VALUES ('wn',?,?,?,?,?)",
                       (norm,key,zh,"cow406bf83:"+ref,i))
    missing = []
    for entry in sorted(exceptions):
        form,pos,base = entry
        if (base,pos) not in valid:
            missing.append(entry)
        else:
            db.execute("INSERT INTO lex_exception VALUES (?,?,?)",entry)
    db.commit()
    counts = {table:db.execute("SELECT COUNT(*) FROM "+table).fetchone()[0]
              for table in ["lex_meta","lex_sense","lex_form","lex_translation","lex_exception"]}
    mapped = db.execute("SELECT count(DISTINCT sense_key) FROM lex_translation").fetchone()[0]
    if (counts["lex_sense"] != 206941 or mapped != 77708
            or db.execute("PRAGMA foreign_key_check").fetchone()
            or db.execute("PRAGMA integrity_check").fetchall() != [('ok',)]):
        raise ValueError("Dictionary validation failed")
    return (dict(buildID=BUILD,frequency=frequency,priority={"bank%1:17:01::":1,"bank%1:14:00::":2}),
            dict(buildID=BUILD,counts=counts,mapped=mapped,excludedExceptions=missing))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--fetch",action="store_true",help="allow pinned build inputs on CI")
    parser.add_argument("--cache",type=Path,default=Path(tempfile.gettempdir()))
    args = parser.parse_args()
    args.cache.mkdir(parents=True,exist_ok=True)
    wn, tab = args.cache / "em-ui08f-wn.tar.gz", args.cache / "em-cow-406bf83.tab"
    acquire(wn,WN_HASH,["https://wordnetcode.princeton.edu/3.0/WordNet-3.0.tar.gz"],args.fetch)
    suffix = COW + "/wns/cow/wn-data-cmn.tab"
    acquire(tab,COW_HASH,["https://raw.githubusercontent.com/omwn/omw-data/"+suffix,
                          "https://cdn.jsdelivr.net/gh/omwn/omw-data@"+suffix],args.fetch)
    for name in ("WordNet-3.0-LICENSE.txt","COW-LICENSE.txt","COW-citation.bib"):
        if not (ROOT / "preflight/licenses" / name).read_bytes():
            raise ValueError(name)
    OUT.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=OUT) as tmp:
        dbpath = Path(tmp)/"lexicon.sqlite"
        db = sqlite3.connect(dbpath)
        try:
            with tarfile.open(wn) as tar:
                rank, report = populate(db,tar,tab)
        finally:
            db.close()
        rankpath = Path(tmp)/"lex-rank.json"
        rankpath.write_bytes(json.dumps(rank,sort_keys=True,separators=(',',':')).encode())
        report["sha256"] = {p.name:hashlib.sha256(p.read_bytes()).hexdigest() for p in (dbpath,rankpath)}
        manifest = Path(tmp)/"lex-manifest.json"
        manifest.write_text(json.dumps(report,sort_keys=True,indent=2),encoding="utf8")
        for item in (rankpath, dbpath, manifest):
            item.replace(OUT/item.name)
        print(report["counts"],"mapped",report["mapped"],"excluded",len(report["excludedExceptions"]))


if __name__ == "__main__":
    main()
