import ipaddress
import unittest
from path_check import classify


class Paths(unittest.TestCase):
    def test_selecting_routes_requires_both_sources(self):
        status = {"BackendState": "Running", "TailscaleIPs": ["100.100.3.2"], "Peer": {
            "example": {"TailscaleIPs": ["100.100.3.3"], "AllowedIPs": ["10.0.0.0/8"],
                        "PrimaryRoutes": ["192.168.6.0/24", "0.0.0.0/0"]}}}
        for ip, sources, on_link, result in [
            ("100.100.3.3", ["100.100.3.2"], False, "Tailscale peer address"),
            ("100.100.3.3", ["192.168.7.2"], False, "unknown"),
            ("192.168.6.5", ["100.100.3.2"], False, "Tailscale subnet route"),
            ("10.0.0.1", ["100.100.3.2"], False, "unknown"),
            ("192.168.6.5", ["192.168.6.1"], True, "on-link interface"),
            ("100.100.3.2", ["100.100.3.2"], False, "self"),
            ("127.0.0.1", [], False, "loopback"),
        ]:
            with self.subTest(result=result, ip=ip):
                self.assertEqual(classify(ipaddress.ip_address(ip), sources, on_link, status), result)


if __name__ == "__main__":
    unittest.main()
