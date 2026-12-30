import json
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest


class LocalBridge(unittest.TestCase):
    def test_booked_rates_and_fractional_fen(self):
        from ledger_mcp import snapshot, summary
        entry = dict(date="2026-04-02", flow="expense", category="food", fen=1,
                     unit="USD", booked=0, exactCny="3/5")
        rows = [entry, dict(entry), dict(entry), dict(date="2026-04-02", flow="income", fen=0, unit="USD")]
        book = dict(format="ledger.book", version=2, bookedRates=[{}], recordCount=len(rows), entries=rows,
                    categories=[dict(id="food", name="餐饮")])
        with TemporaryDirectory() as folder:
            path = Path(folder) / "ledger.json"
            path.write_text(json.dumps(book), encoding="utf-8")
            result = summary(snapshot(path), {"start": "2026-04-01", "end": "2026-04-30"})
            self.assertEqual(result["months"]["2026-04"]["expense"], 2)
            self.assertEqual(result["unpriced"], 1)
            book["version"] = 3
            path.write_text(json.dumps(book), encoding="utf-8")
            with self.assertRaises(ValueError):
                snapshot(path)

    def test_snapshot(self):
        entry = dict(date="2026-04-02", flow="expense", category="food", fen=580,
                     note="secret", account="secret", title="secret", unit="CNY")
        rows = [entry, dict(entry, flow="income", fen=10), dict(entry, flow="transfer"),
                dict(entry, excludeBudget=True), dict(entry, date="2025-04-02"),
                dict(entry, unit="USD", quoted=False, fen=0)]
        book = dict(format="ledger.book", version=1, recordCount=len(rows), entries=rows,
                    categories=[dict(id="food", name="餐饮")])
        args = {"start": "2026-04-01", "end": "2026-04-30"}
        calls = [("initialize", {}), ("notifications/initialized", None), ("tools/list", {}),
                 ("tools/call", dict(name="ledger_summary", arguments=args)),
                 ("tools/call", dict(name="ledger_summary", arguments=dict(args, path="other"))),
                 ("tools/call", dict(name="write", arguments={}))]
        payload = "".join(json.dumps(dict(jsonrpc="2.0", method=method, **(
            {} if p is None else dict(params=p, id=i)))) + "\n" for i, (method, p) in enumerate(calls))
        with TemporaryDirectory() as folder:
            path = Path(folder) / "ledger.json"
            path.write_text(json.dumps(book), encoding="utf-8")
            process = subprocess.run([sys.executable, str(Path(__file__).with_name("ledger_mcp.py")), str(path)],
                                     input=payload, text=True, capture_output=True, timeout=5, check=True)
            self.assertEqual(json.loads(path.read_text(encoding="utf-8")), book)
        self.assertNotIn("secret", process.stdout)
        init, tools, result, bad_arg, bad_tool = map(json.loads, process.stdout.splitlines())
        self.assertIn("protocolVersion", init["result"])
        self.assertEqual(len(tools["result"]["tools"]), 1)
        report = json.loads(result["result"]["content"][0]["text"])
        self.assertEqual(report["months"], {"2026-04": {
            "income": 10, "expense": 1160, "excludedExpense": 580, "expensesByCategory": {"餐饮": 1160}}})
        self.assertEqual(report["unpriced"], 1)
        self.assertTrue(bad_arg["result"]["isError"])
        self.assertIn("error", bad_tool)


if __name__ == "__main__":
    unittest.main()
