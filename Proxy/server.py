"""Run only on a trusted host behind the reviewed HTTPS ingress. No access logging."""
import asyncio
import logging
import os
from pathlib import Path
import socket
import sys
import time

import aiohttp
from aiohttp import web

from .proxy import TONGJI_MODEL, Ledger, Policy, Rejection, encoded, parse, process

# Fixed destinations. Neither the client nor an arbitrary URL can select the destination.
TONGJI_URL = "https://agi.tongji.edu.cn/v1/chat/completions"
UPSTREAM = "https://api.deepseek.com/chat/completions"


def live_config(env):
    try:
        if env.get("ECHO_ENABLE_LIVE") != "1":
            raise ValueError
        tongji = env.get("ECHO_PROVIDER", "deepseek") == "tongji"
        if env.get("ECHO_PROVIDER", "deepseek") not in ("deepseek", "tongji"):
            raise ValueError
        secret = env["TONGJI_API_KEY" if tongji else "DEEPSEEK_API_KEY"]
        config = Path(env["ECHO_POLICY_FILE"])
        file = Path(env["ECHO_LEDGER_FILE"])
        if not (config.is_absolute() and file.is_absolute() and file.is_file()
                and secret.isascii() and secret.isprintable() and secret.strip()):
            raise ValueError
        policy = Policy(**parse(config.read_bytes()))
        now = int(time.time())
        policy.check(now)
        if (policy.model == TONGJI_MODEL) != tongji:
            raise ValueError
        if policy.session_until > now + 86400:
            raise ValueError
        return policy, Ledger(file), secret
    except Rejection as error:
        if error.code == "session_invalid":
            raise
        raise Rejection(503, "unavailable") from None
    except (ValueError, OSError, KeyError, TypeError):
        raise Rejection(503, "unavailable") from None


def campus_connector(env):
    # Optional Windows split-DNS setup. Retain the real hostname for SNI and certificate validation.
    ip, index = env.get("ECHO_CAMPUS_IPV4"), env.get("ECHO_WLAN_INDEX")
    if ip is None and index is None:
        return None
    if (ip not in ("10.67.0.251","10.67.0.252") or not index or not index.isascii()
            or not index.isdecimal() or len(index)>8 or not 0 < int(index) < 2**24):
        raise Rejection(503,"unavailable")

    class Campus(aiohttp.abc.AbstractResolver):
        async def resolve(self, host, port=0, family=socket.AF_INET):
            if host != "agi.tongji.edu.cn" or port != 443:
                raise Rejection(503,"unavailable")
            return [dict(hostname=host,host=ip,port=port,family=socket.AF_INET,proto=socket.IPPROTO_TCP,
                         flags=socket.AI_NUMERICHOST)]

        async def close(self):
            pass

    def wifi(info):
        if sys.platform != "win32" or info[4] != (ip,443):
            raise Rejection(503,"unavailable")
        sock = socket.socket(*info[:3])
        try:
            # Winsock IP_UNICAST_IF is network-order. Never change OS-wide routing.
            sock.setsockopt(socket.IPPROTO_IP,31,int(index).to_bytes(4,"big"))
            return sock
        except Exception:
            sock.close()
            raise

    return aiohttp.TCPConnector(resolver=Campus(),socket_factory=wifi,family=socket.AF_INET)


async def provider(payload, key, *, tongji=False):
    if (payload.get("model") == TONGJI_MODEL) != tongji:
        raise Rejection(503, "unavailable")
    endpoint = TONGJI_URL if tongji else UPSTREAM
    timeout = aiohttp.ClientTimeout(total=8,connect=3,ceil_threshold=15)
    async with aiohttp.ClientSession(connector=campus_connector(os.environ) if tongji else None,
                                     trust_env=False,timeout=timeout,cookie_jar=aiohttp.DummyCookieJar(),
                                     auto_decompress=False) as session:
        async with session.post(endpoint,data=encoded(payload),
                                headers={"Authorization":"Bearer " + key, "Accept-Encoding":"identity",
                                         "Content-Type":"application/json"},allow_redirects=False) as reply:
            if tongji and reply.status == 403 and reply.content_type == "application/json":
                raw = bytearray()
                async for part in reply.content.iter_chunked(4096):
                    if len(raw) + len(part) > 4096:
                        raise Rejection(503, "unavailable")
                    raw.extend(part)
                try:
                    error = parse(raw)
                    message = error.get("error", error).get("message")
                except (ValueError, AttributeError, Rejection):
                    message = None
                if message == "当前网络环境不支持":
                    raise Rejection(503, "upstream_network")
                raise Rejection(503, "unavailable")
            if (reply.status != 200 or reply.content_type != "application/json"
                    or reply.headers.get("Content-Encoding","identity").lower() != "identity"):
                raise Rejection(502,"invalid_result")
            raw = bytearray()
            async for part in reply.content.iter_chunked(4096):
                if len(raw) + len(part) > 65536:
                    raise Rejection(502,"invalid_result")
                raw.extend(part)
            return parse(raw)


async def live(body, auth, notice):
    # Re-read the single registered session to make revocation effective without a restart.
    policy, ledger, key = live_config(os.environ)
    return await process(body,auth,notice,policy,ledger,lambda data: provider(data,key,tongji=policy.model == TONGJI_MODEL))


def application(handle):
    def reply(code,obj):
        return web.Response(body=encoded(obj),status=code,content_type="application/json",
                            headers={"Cache-Control":"no-store"})

    async def route(req):
        try:
            async with asyncio.timeout(10):
                if req.raw_path != "/v1/disambiguations" or any(
                        len(req.headers.getall(name,[])) > 1 for name in
                        ("Authorization","Content-Type","Content-Encoding","X-Notice-Version")):
                    raise Rejection()
                if (req.content_type != "application/json" or (req.charset or "utf-8").lower() != "utf-8"
                        or req.headers.get("Content-Encoding","identity").lower() != "identity"):
                    raise Rejection(415,"unsupported_media")
                if req.content_length is None or "Transfer-Encoding" in req.headers:
                    raise Rejection()
                if req.content_length > 12288:
                    raise Rejection(413,"too_large")
                body = await req.read()
                result = await handle(body,req.headers.get("Authorization",""),req.headers.get("X-Notice-Version",""))
                return reply(200,result)
        except Rejection as error:
            return reply(error.status,dict(version=1,code=error.code))
        except TimeoutError:
            return reply(504,dict(version=1,code="timeout"))
        except Exception:
            return reply(503,dict(version=1,code="unavailable"))

    app = web.Application(client_max_size=12289,handler_args={"auto_decompress":False})
    app.router.add_post("/v1/disambiguations",route)
    return app


if __name__ == "__main__":
    logging.disable(logging.CRITICAL)
    try:
        if len(sys.argv) == 3 and sys.argv[1] == "provision":
            Ledger(os.environ["ECHO_LEDGER_FILE"]).create(sys.argv[2])
        elif sys.argv[1:] == ["serve"]:
            live_config(os.environ)
            web.run_app(application(live),host="127.0.0.1",port=8787,access_log=None,
                        print=None,handler_cancellation=True)
        else:
            raise ValueError
    except Exception:
        raise SystemExit("Disabled. Check the private deployment configuration.") from None
