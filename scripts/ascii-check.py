#!/usr/bin/env python3
"""Keeps source files ASCII: rewrites non-ASCII characters inside Swift files as \\u{XXXX}
escapes (valid in string literals) and fails if any other tracked file has non-ASCII text."""
import pathlib, sys

root = pathlib.Path(__file__).resolve().parent.parent
bad = []
for path in root.rglob("*"):
    if not path.is_file() or any(p in path.parts for p in ("build", ".git", "Assets.xcassets", "Orbit.xcodeproj")):
        continue
    if path.suffix not in (".swift", ".md", ".yml", ".sh", ".py", ".plist", ".entitlements"):
        continue
    text = path.read_text(encoding="utf-8")
    if all(ord(c) < 128 for c in text):
        continue
    if path.suffix == ".swift":
        path.write_text("".join(c if ord(c) < 128 else "\\u{%X}" % ord(c) for c in text), encoding="utf-8")
        print("escaped", path.relative_to(root))
    else:
        bad.append(str(path.relative_to(root)))
if bad:
    print("non-ASCII text in:", *bad, sep="\n  ")
    sys.exit(1)
