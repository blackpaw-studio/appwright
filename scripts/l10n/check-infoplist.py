#!/usr/bin/env python3
"""Fails when an InfoPlist.xcstrings and the usage strings in host/project.yml disagree.

    python3 -I scripts/l10n/check-infoplist.py

project.yml stays the source of the English text; the catalog carries the same keys and English values so that
translators can add to them.
"""

import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
CATALOGS = {
    "OnDeviceSwift": "host/Resources/InfoPlist.xcstrings",
    "LiveProcess": "host/LiveProcess/InfoPlist.xcstrings",
}
USAGE = re.compile(r"\s*(NS\w+UsageDescription):\s*(.+?)\s*$")


def block(lines, key, indent):
    """The lines indented under `<indent spaces><key>:`."""
    header = f"{' ' * indent}{key}:"
    start = next((i for i, line in enumerate(lines) if line.rstrip() == header), None)
    if start is None:
        return []
    rest = lines[start + 1:]
    end = next((i for i, line in enumerate(rest)
                if line.strip() and len(line) - len(line.lstrip()) <= indent), len(rest))
    return rest[:end]


def unquoted(value):
    return value[1:-1] if len(value) > 1 and value[0] == value[-1] and value[0] in "\"'" else value


def usage_strings(project, target):
    """The NS…UsageDescription values of one target. A line parser: the system Python has no YAML module."""
    lines = block(block(project.splitlines(), "targets", 0), target, 2)
    found = {m.group(1): unquoted(m.group(2)) for m in map(USAGE.match, lines) if m}
    if not found:
        raise ValueError(f"no usage strings found for target {target}")
    return found


def differences(expected, catalog):
    strings = catalog["strings"]
    problems = []
    for key in sorted(set(expected) | set(strings)):
        if key not in strings:
            problems.append(f"{key}: missing from the catalog")
        elif key not in expected:
            problems.append(f"{key}: not in project.yml")
        else:
            english = strings[key].get("localizations", {}).get("en", {}).get("stringUnit", {}).get("value")
            if english != expected[key]:
                problems.append(f"{key}: English is {english!r}, project.yml says {expected[key]!r}")
    return problems


def main():
    project = (ROOT / "host/project.yml").read_text(encoding="utf-8")
    problems = [f"{path}: {problem}"
                for target, path in CATALOGS.items()
                for problem in differences(usage_strings(project, target),
                                           json.loads((ROOT / path).read_text(encoding="utf-8")))]
    for problem in problems:
        print(problem, file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
