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

    async def test_tongji_network_rejection(self):
        with patch("Proxy.server.aiohttp.ClientSession") as client:
            session = client.return_value.__aenter__.return_value
            session.post = MagicMock()
            reply = session.post.return_value.__aenter__.return_value
            reply.status = 403
            reply.content_type = "application/json"
            reply.headers = {}
            reply.content.iter_chunked = MagicMock()
            reply.content.iter_chunked.return_value.__aiter__.return_value = [
                '{"error":{"message":"当前网络环境不支持"}}'.encode()]
            with self.assertRaises(Rejection) as error:
                await provider({"model":"DeepSeek-V4.1-Flash"},"fixture",tongji=True)
            self.assertEqual((error.exception.status,error.exception.code),(503,"upstream_network"))
            self.assertEqual(session.post.call_args.args[0],"https://agi.tongji.edu.cn/v1/chat/completions")
            self.assertFalse(session.post.call_args.kwargs["allow_redirects"])
            self.assertEqual(session.post.call_count,1)

    async def test_no_cross_provider_routing(self):
        with patch("Proxy.server.aiohttp.ClientSession") as client:
            with self.assertRaises(Rejection):
                await provider({"model":"DeepSeek-V4.1-Flash"},"fixture")
            with self.assertRaises(Rejection):
                await provider({"model":"deepseek-flash"},"fixture",tongji=True)
            client.assert_not_called()

    async def test_campus_route_only_for_school_gateway(self):
        from Proxy.server import campus_connector
        for env in ({"ECHO_CAMPUS_IPV4":"10.67.0.251"}, {"ECHO_WLAN_INDEX":"3"},
                    {"ECHO_CAMPUS_IPV4":"127.0.0.1","ECHO_WLAN_INDEX":"3"},
                    {"ECHO_CAMPUS_IPV4":"10.67.0.251","ECHO_WLAN_INDEX":"0"}):
            with self.assertRaises(Rejection):
                campus_connector(env)
        self.assertIsNone(campus_connector({}))
        connector = campus_connector({"ECHO_CAMPUS_IPV4":"10.67.0.251","ECHO_WLAN_INDEX":"3"})
        try:
            result = await connector._resolver.resolve("agi.tongji.edu.cn",443)
            self.assertEqual(result[0]["host"],"10.67.0.251")
            with self.assertRaises(Rejection):
                await connector._resolver.resolve("other.invalid",443)
        finally:
            await connector.close()
