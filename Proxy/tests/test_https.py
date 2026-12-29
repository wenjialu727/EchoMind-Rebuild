"""Controlled TLS integration. No real model call, credentials or machine trust change."""
import asyncio
from contextlib import closing
import hashlib
import json
from pathlib import Path
import secrets
import sqlite3
import ssl
import subprocess
import tempfile
import time
import unittest
from unittest.mock import patch
from uuid import uuid4

import aiohttp
from aiohttp import web

from Proxy import server
from Proxy.proxy import Ledger, Policy, process


def sample():
    return dict(version=1, task="disambiguation", requestId=str(uuid4()), sentence="bank by river.",
                target=dict(text="bank", startUTF16=0, lengthUTF16=4),
                candidates=[dict(id="c1", lemma="bank", pos="n", definition="shore")])


def contexts(root):
    cert = root / "tls.pem"
    key = root / "tls.key"
    config = root / "openssl.cnf"
    config.write_text("[req]\ndistinguished_name=dn\n[dn]\n", encoding="ascii")
    subprocess.run(["openssl", "req", "-config", str(config), "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                    "-subj", "/CN=localhost", "-addext", "subjectAltName=IP:127.0.0.1",
                    "-keyout", str(key), "-out", str(cert)], check=True, capture_output=True)
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.load_cert_chain(cert, key)
    client = ssl.create_default_context(cafile=str(cert))
    return tls, client


class ControlledHTTPS(unittest.IsolatedAsyncioTestCase):
    async def start(self, app):
        runner = web.AppRunner(app, access_log=None, handler_cancellation=True)
        await runner.setup()
        self.addAsyncCleanup(runner.cleanup)
        site = web.TCPSite(runner, "127.0.0.1", 0, ssl_context=self.tls)
        await site.start()
        return f"https://127.0.0.1:{runner.addresses[0][1]}"

    async def asyncSetUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.tls, self.client_tls = await asyncio.to_thread(contexts, self.root)
        self.mode = "match"
        self.forwarded = asyncio.Event()
        self.aborted = asyncio.Event()
        self.release = asyncio.Event()
        self.calls = 0
        self.requests = 0
        self.tls_versions = []
        self.trace = []
        self.auth = secrets.token_urlsafe(32)
        self.ledger = Ledger(self.root / "test.sqlite")
        self.ledger.create("CNY")
        cutoff = int(time.time()) + 3600
        self.policy = Policy("test-v1", "deepseek-flash", "CNY", cutoff, cutoff,
                             hashlib.sha256(self.auth.encode()).hexdigest(), 20000, 200, 1, 2, 9,
                             999999, 999999, 999999)
        upstream = web.Application()
        upstream.router.add_post("/chat/completions", self.synthetic)
        self.upstream = await self.start(upstream) + "/chat/completions"
        self.endpoint = await self.start(server.application(self.proxy)) + "/v1/disambiguations"
        self.client = aiohttp.ClientSession(trust_env=False, cookie_jar=aiohttp.DummyCookieJar())
        self.addAsyncCleanup(self.client.close)
        original = aiohttp.ClientSession._request
        destinations = (self.endpoint, self.upstream)

        async def restricted(session, method, url, **kw):
            if str(url) not in destinations:
                raise AssertionError("Only ephemeral test services are allowed")
            kw.setdefault("ssl", self.client_tls)
            return await original(session, method, url, **kw)

        self.enterContext(patch.object(aiohttp.ClientSession, "_request", restricted))
        self.enterContext(patch.object(server, "UPSTREAM", self.upstream))
        self.start_time = time.perf_counter()

    def event(self, label):
        self.trace.append((round((time.perf_counter() - self.start_time) * 1000), label))

    async def asyncTearDown(self):
        if self.trace:
            print(json.dumps(dict(synthetic=True, name=self._testMethodName, events=self.trace,
                                  tls=self.tls_versions, proxy=self.requests, upstream=self.calls)))

    async def proxy(self, body, auth, notice):
        self.requests += 1
        self.event("proxy.receive")
        try:
            return await process(body, auth, notice, self.policy, self.ledger,
                                 lambda payload: server.provider(payload, "fixture"))
        except asyncio.CancelledError:
            self.event("proxy.cancelled")
            self.aborted.set()
            raise

    async def synthetic(self, req):
        self.calls += 1
        self.tls_versions.append(req.transport.get_extra_info("ssl_object").version())
        self.event("local-synthetic.receive")
        payload = await req.json()
        self.assertEqual(payload["model"], self.policy.model)
        self.assertEqual(req.headers["Authorization"], "Bearer fixture")
        self.assertNotIn("requestId", payload["messages"][1]["content"])
        self.forwarded.set()
        if self.mode == "hold":
            await self.release.wait()
        if self.mode == "redirect":
            raise web.HTTPTemporaryRedirect(self.upstream)
        if self.mode == "malformed":
            return web.Response(text='{"model": "wrong", "model": "duplicate"}', content_type="application/json")
        evidence = "fabricated" if self.mode == "bad-clue" else "river"
        content = json.dumps(dict(status="match", candidateId="c1", evidence=evidence))
        return web.json_response(dict(model=self.policy.model,
                                     choices=[dict(finish_reason="stop", message=dict(content=content))],
                                     usage=dict(prompt_tokens=120, completion_tokens=12, total_tokens=132)))

    async def operation(self, data, **extra):
        self.event("client.start." + data["requestId"][:8])
        headers = {"Authorization":"Bearer " + self.auth, "X-Notice-Version":"test-v1",
                   "Accept-Encoding":"identity"}
        async with self.client.post(self.endpoint, json=data, headers=headers,
                                    allow_redirects=False, **extra) as response:
            self.event("client.finish." + str(response.status))
            self.assertEqual(response.headers["Cache-Control"], "no-store")
            return response.status, await response.json()

    def rows(self):
        with closing(sqlite3.connect(self.ledger.path)) as db:
            return db.execute("SELECT state, amount FROM charge ORDER BY rowid").fetchall()

    async def test_tls_double_hop_and_replay(self):
        self.mode = "hold"
        obj = sample()
        task = asyncio.create_task(self.operation(obj))
        await asyncio.wait_for(self.forwarded.wait(), 3)
        await asyncio.sleep(0.03)
        self.assertFalse(task.done())
        self.event("client.event-loop-responsive")
        self.release.set()
        status, data = await task
        self.assertEqual(status, 200)
        self.assertEqual(data,dict(status="match", version=1, requestId=obj["requestId"],
                                  candidateId="c1", evidence="river"))
        self.assertIn(self.tls_versions[0], ("TLSv1.2", "TLSv1.3"))
        self.assertEqual((await self.operation(obj))[0],409)
        self.assertEqual(self.calls,1)
        self.assertEqual(self.rows(), [("settled",144)])

    async def test_cancel_current_task(self):
        self.mode = "hold"
        task = asyncio.create_task(self.operation(sample()))
        await asyncio.wait_for(self.forwarded.wait(),3)
        self.event("client.cancel")
        task.cancel()
        with self.assertRaises(asyncio.CancelledError):
            await task
        await asyncio.wait_for(self.aborted.wait(),3)
        self.release.set()
        await asyncio.sleep(0.05)
        self.assertEqual((self.requests,self.calls),(1,1))
        self.assertEqual(self.rows(), [("reserved",self.policy.ceiling)])

    async def test_timeout_no_automatic_retry(self):
        self.mode = "hold"
        status, data = await asyncio.wait_for(self.operation(sample()),12)
        self.release.set()
        self.assertEqual((status,data["code"]),(504,"timeout"))
        self.assertEqual((self.requests,self.calls),(1,1))
        self.assertEqual(self.rows(), [("reserved",self.policy.ceiling)])

    async def test_invalid_upstream_does_not_reach_client(self):
        for mode in ("bad-clue","redirect","malformed"):
            self.mode = mode
            status, data = await self.operation(sample())
            self.assertEqual((status, data), (502,dict(version=1,code="invalid_result")))
        self.assertEqual((self.requests,self.calls),(3,3))

    async def test_proxy_unavailable_no_fallback(self):
        await self.client.close()
        # No client-authenticated request may reach a local peer with an untrusted certificate.
        self.client = aiohttp.ClientSession(trust_env=False)
        self.addAsyncCleanup(self.client.close)
        with self.assertRaises(aiohttp.ClientConnectorCertificateError):
            await self.operation(sample(), ssl=ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT))
        self.event("client.untrusted")
        self.assertEqual((self.requests,self.calls),(0,0))
        self.assertFalse(self.rows())
