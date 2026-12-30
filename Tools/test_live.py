import unittest, json
from pathlib import Path
from verify_live import validate_live, SCREENS_LIVE

class Live(unittest.TestCase):
    def test_live_export_precedes_regression(self):
        import contextlib, hashlib, io, os, subprocess, tempfile
        from verify_evidence import SCREENS, collect_screens
        from test_evidence import EvidenceTests
        from handoff import validate
        script=Path(__file__).with_name("live.sh").read_text()
        export=script[script.index('python3 Tools/verify_live.py "$data/Documents" "$work/captures" "$work" "$work/summary.json"'):]
        export=export.split('(cd "$ev"')[0].replace('python3 ', 'python ' if os.name=='nt' else 'python3 ')
        bash=Path(os.environ.get('ProgramFiles','C:/Program Files'))/'Git/bin/bash.exe'
        shell=str(bash) if os.name=='nt' and bash.exists() else 'bash'
        with tempfile.TemporaryDirectory(dir='.') as folder:
            base=Path(folder).resolve().relative_to(Path.cwd())
            work=base/'private-live'
            ev=base/'evidence'
            ev.mkdir()
            (base/'Documents').mkdir()
            captures=work/'captures'
            captures.mkdir(parents=True)
            commit='d'*40
            for i,row in enumerate(self.records,1):
                (base/'Documents'/f'S61-c{i}.json').write_text(json.dumps(row))
            (work/'summary.json').write_text(json.dumps(dict(result='Passed',passedTests=1,failedTests=0,skippedTests=0)))
            (work/'live.mov').write_bytes(b'fixture')
            def attach(labels):
                manifest=[]
                for label in labels:
                    name=label+'.png'
                    (captures/name).write_bytes(b'\x89PNG\r\n\x1a\n'+label.encode())
                    manifest.append(dict(exportedFileName=name))
                (captures/'manifest.json').write_text(json.dumps(manifest))
            attach(SCREENS_LIVE)
            env=dict(os.environ,work=work.as_posix(),ev=ev.as_posix(),data=base.as_posix(),GITHUB_SHA=commit)
            subprocess.run([shell,'-euc',export],env=env,check=True)
            attach(SCREENS)
            collect_screens(captures,ev/'screens')
            fixture=EvidenceTests()
            fixture.setUp()
            for name,value in [('summary.json',json.dumps(fixture.summary)),('tests.json',json.dumps(fixture.tree)),
                               ('navigation.mov','fixture'),('revision.txt','commit='+commit),('status.txt','phase=complete\nexit=0')]:
                (ev/name).write_text(value)
            files=[p for p in ev.rglob('*') if p.is_file()]
            self.assertEqual(len(files),52)
            (ev/'SHA256SUMS.txt').write_text(''.join(hashlib.sha256(p.read_bytes()).hexdigest()+'  ./'+p.relative_to(ev).as_posix()+'\n' for p in files))
            with contextlib.redirect_stdout(io.StringIO()):
                validate(ev,commit)
            (ev/'screens'/'45-liveclear.png').unlink()
            with self.assertRaises(FileNotFoundError):
                validate(ev,commit)

    def setUp(self):
        self.records=[dict(candidateId="c1",evidence="of the river",milliseconds=1240,model="deepseek-flash",status=200,requestedUTC="2026-12-29T10:00:00Z"),
                      dict(candidateId="c2",evidence="deposit cash",milliseconds=1780,model="deepseek-flash",status=200,requestedUTC="2026-12-29T10:00:00Z")]
    def test_live(self):
        self.assertEqual(len(SCREENS_LIVE),5)
        validate_live(self.records)
        for values in [[],self.records[:1],self.records[::-1],self.records*2]:
            with self.assertRaises(ValueError):validate_live(values)
    def test_real_timestamp_required(self):
        del self.records[0]["requestedUTC"]
        with self.assertRaises(ValueError):validate_live(self.records)
    def test_no_private_metadata(self):
        for patch in [dict(status=403),dict(evidence="bank"),dict(model="replay"),dict(evidence="imaginary"),
                      dict(candidateId="c2"),dict(milliseconds=-1),dict(header="hidden")]:
            with self.assertRaises(ValueError):validate_live([self.records[0]|patch,self.records[1]])
    def test_reuse_booted_device(self):
        root=Path(__file__).resolve().parents[1]
        live=(root/"Tools/live.sh").read_text()
        self.assertIn("live-udid",live)
        self.assertIn("live-udid",(root/"Tools/ios.sh").read_text())
        self.assertNotIn("simctl create",live)
        self.assertIn("simctl delete",live)
        self.assertIn("testDeepSeekLive.*started",live)
        self.assertIn("S61-c1.used",live)
    def test_review_sync_and_partial_evidence(self):
        root=Path(__file__).resolve().parents[1]
        ui=(root/"iOS/UITests/LaunchTests.swift").read_text("utf8")
        self.assertIn("waitForFeedback()",ui)
        self.assertIn("partial-live",(root/"Tools/live.sh").read_text())
        self.assertIn("partial-live",(root/".github/workflows/live.yml").read_text())
        self.assertNotIn("partial-live",(root/"Tools/handoff.py").read_text())
    def test_live_deadline_isolated(self):
        root=Path(__file__).resolve().parents[1]
        swift=(root/"iOS/App/ProxyTransport.swift").read_text()
        self.assertIn("config:liveConfiguration()",swift)
        self.assertIn("config.timeoutIntervalForResource = 8",swift)
        self.assertIn("config.timeoutIntervalForResource = 25",swift)
    def test_separation(self):
        root=Path(__file__).resolve().parents[1]
        y=(root/".github/workflows/live.yml").read_text()
        self.assertIn("environment: echomind-live",y)
        self.assertEqual(y.count("secrets.DEEPSEEK_API_KEY"),1)
        self.assertNotIn("pull_request",y)
        self.assertLess(y.index("python3 -m unittest discover -s Tools -p test_live.py"),y.index("bash Tools/ios.sh prepare"))
        self.assertLess(y.index("bash Tools/ios.sh prepare"),y.index("bash Tools/live.sh"))
        self.assertLess(y.index("bash Tools/live.sh"),y.index("bash Tools/ios.sh resume"))
        self.assertIn("phase=prepared",(root/"Tools/live.sh").read_text())
        self.assertIn("-skip-testing:EchoUITests/LaunchTests/testDeepSeekLive",(root/"Tools/ios.sh").read_text())
        self.assertIn("-only-testing:EchoUITests/LaunchTests/testDeepSeekLive",(root/"Tools/live.sh").read_text())
        self.assertIn("timeout-minutes: 22",y)
        self.assertIn("timeout-minutes: 38",y)
        self.assertIn("S61-failure.txt",(root/"Tools/live.sh").read_text())
        self.assertIn("S61-failure.txt",(root/"iOS/App/AdviceReplay.swift").read_text())
        self.assertNotIn("SIMCTL_CHILD_", (root/"Tools/live.sh").read_text())
