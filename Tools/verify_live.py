"""Only explicitly verified, public D114 results may leave the disposable simulator."""
from pathlib import Path
import json,sys,re
from verify_evidence import collect_screens

SCREENS_LIVE = ("41-liveconsent","42-liveshore","43-livemoney","44-livecards","45-liveclear")

def validate_live(rows):
    sentences=("We sat on the bank of the river.","Later, I went to the bank to deposit cash.")
    if not isinstance(rows,list) or len(rows)!=2:raise ValueError("expected two receipts")
    for i,(row,sentence) in enumerate(zip(rows,sentences),1):
        allowed={"model","status","milliseconds","requestedUTC","candidateId","evidence"}
        if not isinstance(row,dict) or set(row)-allowed:raise ValueError("unexpected receipt")
        text=row.get("evidence")
        if (row.get("status")!=200 or row.get("candidateId")!="c"+str(i)
            or not re.fullmatch(r"deepseek-(?:flash|v4(?:\.1)?-flash(?:-\d{4})?)",row.get("model",""),re.I)
            or type(row.get("milliseconds"))!=int or not 0<row["milliseconds"]<=60000
            or not isinstance(text,str) or not text.strip() or text not in sentence
            or "bank" in text.lower()
            or not re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z",row.get("requestedUTC",""))):
            raise ValueError("invalid live result")

if __name__=="__main__":
    docs,attachments,target,summary=map(Path,sys.argv[1:5])
    if str(summary)=="partial":
        rows=[json.loads((docs/f"S61-c{i}.json").read_text()) for i in (1,2)]
        validate_live(rows)
        collect_screens(attachments,target/"screens",SCREENS_LIVE[:4])
        (target/"partial.json").write_text(json.dumps(dict(complete=False,commit=sys.argv[5],results=rows)))
        sys.exit(0)
    report=json.loads(summary.read_text())
    if (report["result"],report["passedTests"],report["failedTests"],report["skippedTests"])!=("Passed",1,0,0):
        raise ValueError("live XCTest did not pass")
    rows=[json.loads((docs/f"S61-c{i}.json").read_text()) for i in (1,2)]
    validate_live(rows)
    collect_screens(attachments,target/"screens",SCREENS_LIVE)
    (target/"live.json").write_text(json.dumps({"commit":sys.argv[5],"results":rows},ensure_ascii=False))
