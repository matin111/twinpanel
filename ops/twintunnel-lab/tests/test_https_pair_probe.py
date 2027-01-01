import http.client
import importlib.util
from pathlib import Path
import threading
import unittest
from http.server import HTTPServer

spec = importlib.util.spec_from_file_location("probe", Path(__file__).resolve().parents[1] / "https_pair_probe.py")
lab = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lab)

class ProbeTests(unittest.TestCase):
    def setUp(self):
        self.server = HTTPServer(("127.0.0.1", 0), lab.handler_for("a" * 64))
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()
    def request(self, body, token="a" * 64, path=lab.PATH):
        conn = http.client.HTTPConnection("127.0.0.1", self.server.server_port, timeout=3)
        try:
            conn.request("POST", path, body=body, headers={"Authorization": "Bearer " + token})
            r = conn.getresponse()
            return r.status, r.read(), r.getheader("Cache-Control")
        finally:
            conn.close()
    def test_echo(self):
        for n in (1, 1024, lab.LIMIT):
            b = b"x" * n
            self.assertEqual(self.request(b), (200, b, "no-store, private"))
    def test_auth(self):
        self.assertEqual(self.request(b"x", "wrong")[0], 403)
    def test_size(self):
        self.assertEqual(self.request(b"")[0], 413)
        self.assertEqual(self.request(b"x" * (lab.LIMIT + 1))[0], 413)
    def test_path(self):
        self.assertEqual(self.request(b"x", path="/other")[0], 404)


    def test_directional_modes(self):
        import hashlib
        for mode, payload, expected in (("upload", b"x" * 16384, 32), ("download", b"65536", 65536)):
            c = http.client.HTTPConnection("127.0.0.1", self.server.server_port, timeout=3)
            try:
                c.request("POST", lab.PATH, body=payload, headers={"Authorization": "Bearer " + "a" * 64, "X-TP-Lab-Mode": mode})
                r = c.getresponse()
                body = r.read()
                self.assertEqual(r.status, 200)
                self.assertEqual(len(body), expected)
                self.assertEqual(r.getheader("X-TP-Lab-Mode"), mode)
                self.assertEqual(r.getheader("X-TP-Lab-SHA256"), hashlib.sha256(body).hexdigest())
                if mode == "upload":
                    self.assertEqual(body, hashlib.sha256(payload).digest())
            finally:
                c.close()

    def test_invalid_download(self):
        c = http.client.HTTPConnection("127.0.0.1", self.server.server_port, timeout=3)
        try:
            c.request("POST", lab.PATH, body=b"262145", headers={"Authorization": "Bearer " + "a" * 64, "X-TP-Lab-Mode": "download"})
            self.assertEqual(c.getresponse().status, 400)
        finally:
            c.close()


class AdaptiveTests(unittest.TestCase):
    def run_lab(self, body, exchange):
        return lab.adaptive_transfer(body, exchange, emit=lambda _: None, pause=lambda _: None)

    def test_exact_echo(self):
        body = bytes(range(256)) * 1024
        result = self.run_lab(body, lambda b: b)
        self.assertTrue(result["verified"])
        self.assertEqual(result["bytes"], len(body))
        self.assertEqual(result["retries"], 0)

    def test_retry_does_not_skip_or_duplicate_bytes(self):
        body = bytes(range(251)) * 256
        calls = []
        def exchange(b):
            calls.append(b)
            if len(calls) == 1:
                raise lab.RetryableProbeError("TimeoutError")
            return b
        result = self.run_lab(body, exchange)
        self.assertTrue(result["verified"])
        self.assertEqual(result["retries"], 1)
        self.assertEqual(len(calls[1]), 8192)
        self.assertEqual(b"".join(calls[1:]), body)

    def test_failure_is_bounded(self):
        def exchange(b):
            raise lab.RetryableProbeError("TimeoutError")
        result = self.run_lab(b"a" * 8192, exchange)
        self.assertFalse(result["verified"])
        self.assertEqual(result["attempts"], 4)
        self.assertEqual(result["bytes"], 0)

    def test_bad_echo_stops(self):
        result = self.run_lab(b"a" * 4096, lambda b: b"x" * len(b))
        self.assertFalse(result["verified"])
        self.assertEqual(result["reason"], "integrity_error")
        self.assertEqual(result["attempts"], 1)


if __name__ == "__main__":
    unittest.main()
