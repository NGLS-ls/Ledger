"""Exercise the original Dart exporters against the current importer offline.

Run from a checkout with the indicated release tags and a Dart SDK on PATH.
Only run with trusted local tags, since this executes their ledger models.
"""
import io
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
# These are trusted, known source snapshots. Shallow clones may lack them.
VERSIONS = ("v1.0.0", "v1.0.1", "9281016", "ae54ef1", "9b7ddee", "e17bd71")
DART = r"""
import 'dart:convert';
import 'dart:io';
import 'lib/book.dart';
import 'lib/storage.dart';

void main(List<String> args) {
  setBookDay(DateTime(2026, 12, 29));
  final file = File(args.first);
  final b = args.length == 1 ? LedgerBook.showcase() :
      Library.preview(file.readAsStringSync());
  if (args.length == 1) file.writeAsStringSync(Library.export(b));
  if (args.length == 3) File(args.last).writeAsStringSync(Library.export(b));
  final encoded = encodeBook(b);
  List<Object> rows(Iterable<Entry> source) => [
    for (final e in source.toList()..sort((a,b) => a.id.compareTo(b.id)))
      [e.id,e.fen,e.raw,e.received,e.unit,e.targetUnit,e.account,e.to,e.day,
       e.time,e.flow.name,e.intent.name,e.title,e.categoryId,e.repeat.name,
       e.everyDays,e.note,e.excludeBudget,e.occurrence,e.link,e.paused]
  ];
  print(jsonEncode({
    'settings':[b.budget,b.weekBudget,b.weekStart,b.statementDay,b.base],
    'accounts': [for (final a in b.accounts)
      [a.id,a.name,a.type.name,a.unit,a.opening,a.tail,a.style,a.icon,
       a.emblem,a.archived,a.limit,a.dueDay,a.included,a.track,b.balance(a.id)]],
    'issuerFields':[for (final a in encoded['accounts'])
      [a['id'],a.containsKey('bank'),a['bank'],a['network'],a['cardImage']]],
    'records':rows(b.records.values),'plans':rows(b.plans.values)
  }));
}
"""


def check(version: str, dart: str) -> None:
    with TemporaryDirectory(prefix="ledger-compat-") as directory:
        tmp = Path(directory)
        raw = subprocess.check_output(
            ["git", "archive", "--format=tar", version, "lib"], cwd=ROOT / "app"
        )
        with tarfile.open(fileobj=io.BytesIO(raw)) as archive:
            archive.extractall(tmp, filter="data")
        script = tmp / "check.dart"
        script.write_text(DART, encoding="utf-8")

        def snapshot(*args):
            return json.loads(subprocess.check_output(
                [dart, "--disable-dart-dev", script, *args], cwd=tmp
            ))

        legacy = snapshot("old.json")
        # Resolve the current library via a file URI. The old tree stays isolated.
        current_lib = (ROOT / "app" / "lib").as_uri()
        script.write_text(DART.replace("'lib/", f"'{current_lib}/"), encoding="utf-8")
        imported = snapshot("old.json", "upgrade", "roundtrip.json")
        restored = snapshot("roundtrip.json", "reopen")
        for stage, book in (("upgrade", imported), ("reopen", restored)):
            for key, value in legacy.items():
                if book[key] != value:
                    raise RuntimeError(f"{version} {stage} mismatch in {key}")
        counts = [f"{len(legacy[k])} {k}" for k in ("accounts", "records", "plans")]
        print(version, *counts, "OK", flush=True)


if __name__ == "__main__":
    executable = shutil.which("dart")
    if not executable:
        sys.exit("Dart SDK not found")
    for tag in sys.argv[1:] or VERSIONS[:2]:
        if tag not in VERSIONS:
            sys.exit(f"Unknown snapshot {tag}")
        check(tag, executable)
