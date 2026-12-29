"""Run only on a trusted host behind the reviewed HTTPS ingress. No access logging."""
import asyncio
import logging
import os
from pathlib import Path
import sys
import time

import aiohttp
from aiohttp import web

from .proxy import Ledger, Policy, Rejection, encoded, parse, process

# Fixed by the application. No environment, request or policy override.
UPSTREAM = "https://api.deepseek.com/chat/completions"


def live_config(env):
    try:
        if env.get("ECHO_ENABLE_LIVE") != "1":
            raise ValueError
        secret = env["DEEPSEEK_API_KEY"]
        config = Path(env["ECHO_POLICY_FILE"])
        file = Path(env["ECHO_LEDGER_FILE"])
        if not (config.is_absolute() and file.is_absolute() and file.is_file()
                and secret.isascii() and secret.isprintable() and secret.strip()):
            raise ValueError
        policy = Policy(**parse(config.read_bytes()))
        now = int(time.time())
        policy.check(now)
        if policy.session_until > now + 86400:
            raise ValueError
        return policy, Ledger(file), secret
    except Rejection as error:
        if error.code == "session_invalid":
            raise
        raise Rejection(503, "unavailable") from None
    except (ValueError, OSError, KeyError, TypeError):
        raise Rejection(503, "unavailable") from None


async def provider(payload, key):
    timeout = aiohttp.ClientTimeout(total=8,connect=3,ceil_threshold=15)
    async with aiohttp.ClientSession(trust_env=False,timeout=timeout,cookie_jar=aiohttp.DummyCookieJar(),
                                     auto_decompress=False) as session:
        async with session.post(UPSTREAM,data=encoded(payload),
                                headers={"Authorization":"Bearer " + key, "Accept-Encoding":"identity",
                                         "Content-Type":"application/json"},allow_redirects=False) as reply:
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
    return await process(body,auth,notice,policy,ledger,lambda data: provider(data,key))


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
