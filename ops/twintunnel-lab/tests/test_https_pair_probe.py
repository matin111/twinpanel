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

if __name__ == "__main__":
    unittest.main()
