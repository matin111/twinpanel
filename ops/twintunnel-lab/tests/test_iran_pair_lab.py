import importlib.util
import ipaddress
from pathlib import Path
import unittest

p = Path(__file__).resolve().parents[1] / "iran_pair_lab.py"
spec = importlib.util.spec_from_file_location("lab", p)
lab = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lab)

class LabTests(unittest.TestCase):
    def test_loss(self):
        self.assertEqual(lab.parse_loss("10 transmitted, 2 received, 80% packet loss"), 80)
        self.assertEqual(lab.parse_loss("10 transmitted, 10 received, 0% packet loss"), 0)
        self.assertIsNone(lab.parse_loss("error"))
    def test_conflicts(self):
        n = ipaddress.ip_network("198.18.250.0/30")
        self.assertIsNone(lab.network_conflict(n,[{"dst":"default"},{"dst":"10.0.0.0/8"}]))
        self.assertEqual(lab.network_conflict(n,[{"dst":"198.18.0.0/15"}]),"198.18.0.0/15")
    def test_modes_separate(self):
        a,b = lab.MODES.values()
        self.assertNotEqual(a[0],b[0])
        self.assertNotEqual(a[2],b[2])
        self.assertFalse(ipaddress.ip_network(a[1]).overlaps(ipaddress.ip_network(b[1])))
    def test_public_key(self):
        import base64
        valid = base64.b64encode(bytes(32)).decode()
        self.assertEqual(lab.public_key(valid),valid)
        with self.assertRaises(ValueError):
            lab.public_key("invalid")

if __name__ == "__main__":
    unittest.main()
