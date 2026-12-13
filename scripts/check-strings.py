#!/usr/bin/env python3
"""Report localizable keys that have no English translation, and translations no key uses.

Run from the repository: python3 scripts/check-strings.py
"""
import re
import subprocess
import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
keys = {__import__("json").loads(line) for line in subprocess.run(
    [str(root / "scripts/localized-keys.sh")], capture_output=True, text=True, check=True
).stdout.splitlines()}

entry = re.compile(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";\s*$')
def unescape(s: str) -> str:
    return s.encode("utf-8").decode("unicode_escape").encode("latin-1").decode("utf-8")

translated = set()
for line in (root / "Resources/en.lproj/Localizable.strings").read_text(encoding="utf-8").splitlines():
    if m := entry.match(line):
        translated.add(unescape(m.group(1)))

# Keys without Japanese text (numbers, "%@  ·  %@", …) need no translation.
needs = {k for k in keys if re.search(r"[\u3040-\u30ff\u4e00-\u9fff\uff01-\uff5e「」、（）]", k)}
missing = sorted(needs - translated)
unused = sorted(translated - keys)
for k in missing:
    print(f"missing: {k!r}")
for k in unused:
    print(f"unused:  {k!r}")
print(f"{len(needs)} keys, {len(missing)} missing, {len(unused)} unused")
sys.exit(1 if missing else 0)
