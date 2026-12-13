#!/bin/zsh
# Print every localizable key in the app (LocalizedStringKey literals and L("…") calls),
# one JSON string per line. Used by check-strings.py.
set -euo pipefail
root=${0:A:h:h}
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
mkdir -p "$out/obj"
(cd "$out/obj" && swiftc -c -module-name Gijiroku -emit-localized-strings -emit-localized-strings-path "$out" \
    $(find "$root/Sources" -name '*.swift') >/dev/null 2>&1)
python3 - "$out" <<'PY'
import glob, json, sys
keys = set()
for f in glob.glob(sys.argv[1] + "/*.stringsdata"):
    for entries in json.load(open(f)).get("tables", {}).values():
        keys.update(e["key"] for e in entries)
for k in sorted(keys):
    print(json.dumps(k, ensure_ascii=False))
PY
