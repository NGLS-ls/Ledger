"""Run with python -B tools/test_ledger_phone.py. Uses no real hosts or books."""
import hashlib
import io
import json
import subprocess
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

import ledger_phone as api


class StubTLS:
    def __init__(self):
        self.messages = []
        self.closed = False

    def getpeercert(self, binary_form):
        return b"fixture"

    def sendall(self, data):
        self.messages.append(data)

    def makefile(self, mode):
        return io.BytesIO(b'123456\n{"result":{"details":false}}\n')

    def settimeout(self, timeout):
        pass

    def close(self):
        self.closed = True


class TestPhone(unittest.TestCase):
    def test_stdio_startup_has_no_automatic_connection(self):
        calls = [{"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18"}},
                 {"jsonrpc": "2.0", "method": "notifications/initialized"},
                 {"jsonrpc": "2.0", "id": 2, "method": "tools/list"},
                 {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "ledger_status"}}]
        res = subprocess.run([sys.executable, "-I", "-B", str(Path(api.__file__))],
                             input="".join(json.dumps(m) + "\n" for m in calls), text=True,
                             capture_output=True, check=True, timeout=10)
        results = [json.loads(line)["result"] for line in res.stdout.splitlines()]
        self.assertEqual(results[0]["protocolVersion"], "2025-06-18")
        names = {tool["name"] for tool in results[1]["tools"]}
        self.assertEqual(names, {"ledger_connect", "ledger_status", "ledger_summary", "ledger_entries",
                                 "ledger_categories", "ledger_propose", "ledger_disconnect"})
        self.assertTrue(results[2]["isError"])

    def test_only_private_ipv4_addresses_are_allowed(self):
        for address in ("localhost", "127.0.0.1", "8.8.8.8", "169.254.169.254", "172.32.1.1", "::1",
                        "10.0.0.1:80", "10.0.0.3/other"):
            with self.assertRaises(ValueError):
                api.destination(address + "/" + "a" * 32)

    @patch("ledger_phone.socket.create_connection")
    @patch("ledger_phone.ssl.SSLContext")
    def test_verify_first_and_require_new_session_after_disconnect(self, context, connect):
        phone = api.Phone()
        tls = StubTLS()
        context.return_value.wrap_socket.return_value = tls
        self.assertIn("error", phone.connect("192.168.0.2/" + "0" * 32))
        self.assertTrue(tls.closed)
        self.assertEqual(tls.messages, [])
        tls = StubTLS()
        context.return_value.wrap_socket.return_value = tls
        pin = hashlib.sha256(b"fixture").hexdigest()[:32]
        out = phone.connect("192.168.0.2/" + pin)
        self.assertEqual(out["code"], "123456")
        self.assertEqual(phone.call("ledger_status", {}), {"details": False})
        self.assertEqual(json.loads(tls.messages[1]), {"method": "status", "args": {}})
        self.assertIn("error", phone.call("ledger_propose", {"changes": ["a" * 32768]}))
        phone.close()
        self.assertTrue(tls.closed)
        self.assertIn("error", phone.call("ledger_entries", {}))
        self.assertEqual(connect.call_count, 2)


if __name__ == "__main__":
    unittest.main()
