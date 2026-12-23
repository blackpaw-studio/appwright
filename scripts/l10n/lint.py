#!/usr/bin/env python3
"""Fails on user-facing text that would not be localized.

    python3 -I scripts/l10n/lint.py [--root DIR] [PATH...]      (PATH defaults to every host source root)

Rules:
  non-literal  A SwiftUI title (Text, Label, Button, .navigationTitle, ...) given a String built elsewhere. User data
               is written `Text(verbatim:)`; a String already localized where it was built keeps `Text(x)` with a
               trailing `// l10n: <source type>`.
  no-bundle    A localized call in EditRunKit without `bundle:`, which would read the app's catalog.
  plural       A plural built by hand (`n == 1 ? "file" : "files"`); it belongs in the catalog's plural variations.

The check is syntactic: text that reaches a view through a custom view's parameter is not seen, nor is a UIKit title.
Files that stay English are listed in scope.py.
"""

import argparse
import collections
import dataclasses
import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))  # python -I leaves the script's directory off
import scope  # noqa: E402

# Files where `== 1 ? "` chooses something other than user-facing wording.
ENGLISH_PLURAL_FILES = (
    "host/EditRunKit/Sources/EditRunKit/Localization/StringsCatalogCompiler.swift",  # a printf specifier
)

# Calls whose first unlabeled argument is text the user reads. Those after "Text" have no `bundle:` parameter.
TITLE_CALLS = (
    "Text", "Label", "Button", "Section", "TextField", "SecureField", "Toggle", "Picker", "Menu", "Link", "Stepper",
    "DatePicker", "ColorPicker", "ShareLink", "Tab", "DisclosureGroup", "ProgressView", "LabeledContent",
    "ContentUnavailableView", "CommandMenu", "navigationTitle", "navigationSubtitle", "accessibilityLabel",
    "accessibilityHint", "accessibilityValue", "alert", "confirmationDialog", "help", "searchable",
)
CALL = re.compile(r"(?<![\w$])(?<!func )(?<!case )(" + "|".join(TITLE_CALLS) + r")\(")
LOCALIZED_CALL = re.compile(
    r"(?<![\w$])(?:(?:String|AttributedString)\(\s*localized:|(?:LocalizedStringResource|NSLocalizedString)\()\s*")
PLURAL = re.compile(r"[!=]=\s*1\s*\?\s*#*\"")
LABEL = re.compile(r"\s*([A-Za-z_]\w*)\s*:")
MARKER = re.compile(r"//\s*l10n:\s*\S")
TERNARY = re.compile(r"(?<=\s)\?(?=\s)")


@dataclasses.dataclass(frozen=True)
class Violation:
    line: int
    rule: str
    message: str


@dataclasses.dataclass(frozen=True)
class Source:
    code: str      # the source with comments blanked and literal text replaced, so only syntax is left
    literals: dict  # opening delimiter offset -> (end offset, is empty)
    marked: set    # lines carrying a `// l10n: <source>` marker

    def line(self, offset):
        return self.code.count("\n", 0, offset) + 1


def scan(text):
    """Separates code from comments and string literals. Interpolations stay code."""
    out, literals, marked = list(text), {}, set()

    def blank(start, end, fill):
        for i in range(start, end):
            if out[i] != "\n":
                out[i] = fill

    def code(i, depth):
        """Reads code from `i`; inside an interpolation, returns after its closing parenthesis."""
        while i < len(text):
            if text.startswith("//", i):
                end = text.find("\n", i)
                end = len(text) if end < 0 else end
                if MARKER.match(text, i):
                    marked.add(text.count("\n", 0, i) + 1)
                blank(i, end, " ")
                i = end
            elif text.startswith("/*", i):
                end, level = i + 2, 1
                while end < len(text) and level:
                    step = 2 if text.startswith(("/*", "*/"), end) else 1
                    level += {"/*": 1, "*/": -1}.get(text[end:end + 2], 0)
                    end += step
                blank(i, end, " ")
                i = end
            elif opening := re.compile(r'(#*)("""|")').match(text, i):
                i = literal(opening)
            else:
                if depth is not None:
                    depth += {"(": 1, ")": -1}.get(text[i], 0)
                    if depth == 0:
                        return i + 1
                i += 1
        return i

    def literal(opening):
        hashes, quote = opening.group(1), opening.group(2)
        closing, escape = quote + hashes, "\\" + hashes
        i, empty = opening.end(), True
        while i < len(text) and not text.startswith(closing, i):
            if quote == '"' and text[i] == "\n":
                break  # unterminated: don't swallow the rest of the file
            empty = False
            if text.startswith(escape + "(", i):
                blank(i, i + len(escape), "_")
                i = code(i + len(escape), 0)
            else:
                step = len(escape) + 1 if text.startswith(escape, i) else 1
                blank(i, i + step, "_")
                i += step
        end = min(i + len(closing), len(text))
        literals[opening.start()] = (end, empty)
        return end

    code(0, None)
    return Source("".join(out), literals, marked)


def split(source, start, end, separator):
    """The spans of `[start, end)` between top-level matches of `separator` (a compiled pattern)."""
    spans, depth, begin, i = [], 0, start, start
    while i < end:
        if i in source.literals:
            i = source.literals[i][0]
            continue
        match = separator.match(source.code, i, end) if depth == 0 else None
        if match:
            spans.append((begin, i))
            i = begin = match.end()
            continue
        depth += 1 if source.code[i] in "([{" else -1 if source.code[i] in ")]}" else 0
        i += 1
    return spans + [(begin, end)]


def closing_paren(source, opening):
    depth = 0
    for i in range(opening, len(source.code)):
        depth += {"(": 1, ")": -1}.get(source.code[i], 0)
        if depth == 0:
            return i
    return len(source.code)


def trim(source, start, end):
    while start < end and source.code[start].isspace():
        start += 1
    while end > start and source.code[end - 1].isspace():
        end -= 1
    return start, end


def leaves(source, start, end):
    """What an expression can evaluate to, looking through parentheses, `?:` and `??`: "literal", "localized"
    (text localized or checked where it is built), "empty" or "other"."""
    start, end = trim(source, start, end)
    if source.code.startswith("(", start) and closing_paren(source, start) == end - 1:
        return leaves(source, start + 1, end - 1)
    condition = split(source, start, end, TERNARY)
    if len(condition) > 1:
        rest = condition[0][1] + 1
        branches = split(source, rest, end, re.compile(r"(?<=\s):(?=\s)"))
        if len(branches) > 1:
            return leaves(source, *branches[0]) + leaves(source, branches[0][1] + 1, end)
    fallbacks = split(source, start, end, re.compile(r"\?\?"))
    if len(fallbacks) > 1:
        return [kind for span in fallbacks for kind in leaves(source, *span)]
    if start in source.literals and source.literals[start][0] == end:
        return ["empty" if source.literals[start][1] else "literal"]
    call = re.compile(r"(?:String\(\s*localized:|Text\(|Image\()").match(source.code, start, end)
    if call and closing_paren(source, source.code.index("(", start)) <= end - 1:
        # `Text(...)`, possibly followed by modifiers, but not joined to something else.
        tail = source.code[closing_paren(source, source.code.index("(", start)) + 1:end].strip()
        if not tail or tail.startswith("."):
            return ["localized"]
    return ["other"]


def arguments(source, opening):
    """(label or None, start, end) of each argument of the call whose `(` is at `opening`."""
    result = []
    for start, end in split(source, opening + 1, closing_paren(source, opening), re.compile(",")):
        start, end = trim(source, start, end)
        if start == end:
            continue
        label = LABEL.match(source.code, start, end)
        result.append((label.group(1), label.end(), end) if label else (None, start, end))
    return result


def names_module(source, args):
    return any(label == "bundle" and re.search(r"\bmodule\b", source.code[start:end]) for label, start, end in args)


def title_violations(source, match, package):
    name, args = match.group(1), arguments(source, match.end() - 1)
    titles = [arg for i, arg in enumerate(args) if (i == 0 and arg[0] is None) or (name == "searchable" and arg[0] == "prompt")]
    # `Text(date, style:)` and `Text(value, format:)` format a value; there is no title to translate.
    if not titles or (name == "Text" and any(label in ("style", "format") for label, _, _ in args)):
        return
    line = source.line(match.start())
    if source.marked.intersection(range(line, source.line(titles[-1][2]) + 1)):
        return
    for _, start, end in titles:
        kinds = leaves(source, start, end)
        if "other" in kinds:
            yield Violation(line, "non-literal",
                            f"{name} gets a String built elsewhere: use Text(verbatim:) or mark it `// l10n: <source>`")
        elif package and "literal" in kinds and not (name == "Text" and names_module(source, args)):
            fix = "add bundle: .module" if name == "Text" else "use String(localized:bundle:) or Text(_, bundle:)"
            yield Violation(line, "no-bundle", f"{name} literal reads the app's catalog: {fix}")


def localized_violations(source):
    for match in LOCALIZED_CALL.finditer(source.code):
        opening = source.code.index("(", match.start())
        # A variable passed here is already a resource or a key built elsewhere; only a literal needs the bundle.
        if match.end() in source.literals and not names_module(source, arguments(source, opening)):
            yield Violation(source.line(match.start()), "no-bundle", "localized string without bundle: .module")


def lint(text, path):
    """The violations in one Swift file, in line order. `path` is relative to the repository root."""
    source, package = scan(text), scope.is_package(path)
    found = []
    if re.search(r"^\s*(?:@\w+\s+)?import\s+SwiftUI\b", source.code, re.MULTILINE):
        for match in CALL.finditer(source.code):
            found.extend(title_violations(source, match, package))
    if package:
        found.extend(localized_violations(source))
    if path not in ENGLISH_PLURAL_FILES:
        found.extend(Violation(source.line(m.start()), "plural", "plural built by hand: use a catalog plural variation")
                     for m in PLURAL.finditer(source.code))
    return sorted(found, key=lambda violation: violation.line)


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--root", default=pathlib.Path(__file__).resolve().parents[2], type=pathlib.Path,
                        help="the directory paths are relative to (default: the repository)")
    parser.add_argument("paths", nargs="*", default=list(scope.ROOTS))
    options = parser.parse_args(argv)

    files = set()
    for name in options.paths:
        path = options.root / name
        if not path.exists():
            print(f"l10n-lint: no such path: {path}", file=sys.stderr)
            return 2
        files.update([path] if path.is_file() else path.rglob("*.swift"))

    counts = collections.Counter()
    for file in sorted(files):
        relative = file.relative_to(options.root).as_posix()
        if not scope.in_scope(relative):
            continue
        for violation in lint(file.read_text(encoding="utf-8"), relative):
            counts[scope.owner(relative)] += 1
            print(f"{relative}:{violation.line}: {violation.rule}: {violation.message}")
    if counts:
        print(f"\n{sum(counts.values())} violations")
        for step, count in sorted(counts.items()):
            print(f"  {step}: {count}")
    return 1 if counts else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
