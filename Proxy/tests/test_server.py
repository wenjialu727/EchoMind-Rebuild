import logging
import unittest
from unittest.mock import MagicMock, patch

from aiohttp.test_utils import TestClient, TestServer

from Proxy.proxy import Rejection
from Proxy.server import application, live_config, provider


class Boundary(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.calls = []

        async def handle(body, auth, notice):
            self.calls.append((body,auth,notice))
            return {"version":1, "status":"uncertain"}

        self.client = TestClient(TestServer(application(handle)))
        await self.client.start_server()
        self.addAsyncCleanup(self.client.close)

    async def test_strict_endpoint(self):
        headers = {"Content-Type":"application/json", "Authorization":"Bearer fixture", "X-Notice-Version":"v1"}
        path = "/v1/disambiguations"
        for changes, size, code in [({"Content-Type":"text/html"},4,415),({"Content-Encoding":"gzip"},1,415),
                                    ({},12289,413),({"Content-Type":"application/json;charset=latin1"},2,415)]:
            async with self.client.post(path,data=b"x"*size,headers=headers | changes) as response:
                self.assertEqual(response.status,code)
                self.assertEqual(set(await response.json()),{'code','version'})
        async with self.client.get(path) as response:
            self.assertEqual(response.status,405)
        async with self.client.post(f"{path}?id=x",data=b"{}",headers=headers) as response:
            self.assertEqual(response.status,400)
        async with self.client.post("/other",data=b"{}",headers=headers) as response:
            self.assertEqual(response.status,404)
        self.assertFalse(self.calls)
        async with self.client.post(path,data=b"{}",headers=headers) as response:
            self.assertEqual(response.status,200)
            self.assertIn("no-store",response.headers['Cache-Control'])
        self.assertEqual(self.calls,[(b"{}","Bearer fixture","v1")])

    async def test_no_live_by_default(self):
        with self.assertRaises(Rejection):
            live_config({})
        with self.assertRaises(Rejection):
            live_config({"ECHO_ENABLE_LIVE":"1"})

    async def test_no_leak(self):
        async def fault(*_):
            raise RuntimeError("test-private-text")
        async with TestClient(TestServer(application(fault))) as client:
            with self.assertNoLogs(level=logging.ERROR):
                async with client.post("/v1/disambiguations",json={"test":"test-private-text"}) as reply:
                    self.assertEqual(reply.status,503)
                    self.assertEqual(await reply.json(),{"version":1,"code":"unavailable"})

    async def test_upstream_redirect_is_not_followed(self):
        with patch("Proxy.server.aiohttp.ClientSession") as client:
            session = client.return_value.__aenter__.return_value
            session.post = MagicMock()
            session.post.return_value.__aenter__.return_value.status = 302
            with self.assertRaises(Rejection):
                await provider({"test":"fixture"},"fixture")
            self.assertEqual(session.post.call_count,1)
            self.assertFalse(session.post.call_args.kwargs["allow_redirects"])
            self.assertFalse(client.call_args.kwargs["trust_env"])
            self.assertLess(client.call_args.kwargs["timeout"].total,12)
