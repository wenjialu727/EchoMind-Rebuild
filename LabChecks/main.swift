import Foundation

func check(_ text:String,_ start:Int,_ end:Int) -> VoiceLine {
    VoiceLine(text,start,end)
}
let raw = [check(" the first word",0,7740),check(" next word.",7740,10580)]
let ok = try ASRSegmentCheck.plan(raw,duration:11000)
precondition(ok.lines.count == 2 && ok.lines[1].start == 7740 && ok.lines[1].end == 10580)
precondition(ok.body == "the first word\n\nnext word.")
precondition(ok.active(7740) != ok.active(7739) && ok.active(10580) == nil)
for broken in [
    [],[check("[BLANK_AUDIO]",0,5000)],[check("(noise)",0,3000)],
    [check("good",-1,200)],[check("bad",0,11200)],[check("bad",500,500)],
    [check("one",0,1000),check("two",500,1200)],
    [check("one",0,1000),check("two",1000,1000)],
    [check("  ",0,1100)],[check("real",0,700),check("[Music]",700,900)]
] {
    precondition((try? ASRSegmentCheck.plan(broken,duration:11000)) == nil)
}
let short = try ASRSegmentCheck.plan([check("voice",0,11030)],duration:11000)
precondition(short.lines.first?.end == 11000)
print("segment checks passed")
