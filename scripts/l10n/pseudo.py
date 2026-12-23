#!/usr/bin/env python3
"""Writes a copy of a String Catalog with an en-XA language: every English string wrapped in ⟦…⟧.

    python3 -I scripts/l10n/pseudo.py <in.xcstrings> <out.xcstrings>

The table name comes from the file name, so give the copy the same name as the original.
"""

import json
import pathlib
import sys

LANGUAGE = "en-XA"
# In these tables a key without an English value is the text itself; an InfoPlist key is only a plist key.
KEY_IS_NOT_TEXT = ("InfoPlist",)


def wrap(value):
    return f"⟦{value}⟧"


def wrap_unit(unit):
    return {**unit, "value": wrap(unit["value"])}


def pseudo_localization(english):
    """The en-XA form of one English localization: a string, plural or device variations, or a string set."""
    if "stringUnit" in english:
        # With substitutions, the variations inside them are fragments of this sentence: wrapping them would nest ⟦⟧.
        return {**english, "stringUnit": wrap_unit(english["stringUnit"])}
    if "stringSet" in english:
        values = [wrap(value) for value in english["stringSet"]["values"]]
        return {**english, "stringSet": {**english["stringSet"], "values": values}}
    if "variations" in english:
        variations = {kind: {case: pseudo_localization(inner) for case, inner in cases.items()}
                      for kind, cases in english["variations"].items()}
        return {**english, "variations": variations}
    raise ValueError(f"unknown localization shape: {sorted(english)}")


def pseudo_entry(key, entry, table):
    """The entry with en-XA added, or None when the catalog has no English text to wrap."""
    if entry.get("shouldTranslate") is False:
        return None
    localizations = entry.get("localizations", {})
    english = localizations.get("en")
    if english is None:
        if table in KEY_IS_NOT_TEXT:
            return None
        english = {"stringUnit": {"state": "translated", "value": key}}
    return {**entry, "localizations": {**localizations, LANGUAGE: pseudo_localization(english)}}


def pseudo_catalog(catalog, table):
    entries = {key: pseudo_entry(key, entry, table) for key, entry in catalog["strings"].items()}
    return {**catalog, "strings": {key: entry for key, entry in entries.items() if entry is not None}}


def main(argv):
    if len(argv) != 2:
        print("usage: pseudo.py <in.xcstrings> <out.xcstrings>", file=sys.stderr)
        return 2
    source, destination = map(pathlib.Path, argv)
    catalog = json.loads(source.read_text(encoding="utf-8"))
    destination.write_text(json.dumps(pseudo_catalog(catalog, source.stem), ensure_ascii=False, indent=2),
                           encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
