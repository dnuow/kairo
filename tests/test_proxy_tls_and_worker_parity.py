from contextlib import nullcontext
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tools import kairo_media_proxy as proxy_module
from tools.kairo_media_proxy import MediaProxy, ProxyError, serve_proxy


class ProxyTlsAndWorkerParity(unittest.TestCase):
    def test_refresh_and_serve_proxy_preserve_sanitized_tls_errors(self):
        tls_messages = [
            "TLS issuer unavailable. Check the server certificate chain and trusted CAs.",
            "TLS name mismatch. Use the hostname on the certificate in the server URL.",
            "Self-signed TLS certificate. Use a certificate trusted by this device.",
            "Untrusted TLS certificate. Check that this device trusts the issuing CA.",
            "Cannot read the CA certificates in SSL_CERT_FILE. Check the PEM file.",
        ]
        with tempfile.TemporaryDirectory() as tmp:
            req = {
                "action": "proxy",
                "config_dir": tmp,
                "state_path": str(Path(tmp) / "ready.json"),
                "owner": os.getpid(),
                "source_id": "s1",
                "item_id": "i1",
            }
            watch = lambda _pid: nullcontext(lambda: True)
            for msg in tls_messages:
                with self.subTest(msg=msg):
                    with self.assertRaises(ProxyError) as ctx:
                        MediaProxy(lambda m=msg: {"ok": False, "error": m})
                    self.assertEqual(ctx.exception.message, msg)
                    with patch.object(proxy_module, "handle_request", return_value={"ok": False, "error": msg}):
                        res = serve_proxy(req, watch)
                    self.assertEqual(res, {"ok": False, "error": msg})

            # Non-TLS internal errors must still collapse to SAFE_ERROR.
            with patch.object(proxy_module, "handle_request", return_value={"ok": False, "error": "secret internal host"}):
                res = serve_proxy(req, watch)
            self.assertEqual(res, {"ok": False, "error": proxy_module.SAFE_ERROR})

    def test_upstream_selects_opener_per_redirect_hop(self):
        proxy = MediaProxy(lambda: {"ok": True, "url": "http://example.test/start", "headers": {}})
        seen_urls = []

        class FakeResponse:
            def __init__(self, code, headers=None):
                self.code = code
                self.headers = headers or {}
                self.closed = False

            def close(self):
                self.closed = True

        class FakeOpener:
            def __init__(self, url):
                self.url = url

            def open(self, req, timeout=None):
                if req.full_url == "http://example.test/start":
                    return FakeResponse(302, {"Location": "https://example.test/secure"})
                return FakeResponse(200)

        def fake_media_opener(url, *handlers):
            seen_urls.append(url)
            return FakeOpener(url)

        with patch.object(proxy_module, "media_opener", side_effect=fake_media_opener):
            resp, final_url = proxy.upstream("http://example.test/start")
        self.assertEqual(resp.code, 200)
        self.assertEqual(final_url, "https://example.test/secure")
        self.assertEqual(seen_urls, ["http://example.test/start", "https://example.test/secure"])

    def test_relay_worker_supports_discontinuity_sequence_and_queue_edits(self):
        relay = (Path(__file__).resolve().parent.parent / "tools" / "jams-worker" / "relay.mjs").read_text(encoding="utf-8")
        self.assertIn("DISCONTINUITY-SEQUENCE", relay)
        self.assertIn('"move", "select", "remove"', relay)
        self.assertIn("before !== undefined", relay)


if __name__ == "__main__":
    unittest.main()
