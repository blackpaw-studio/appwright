"""Which Swift files hold user-facing text, and which conversion step of #19 owns each.

Shared by lint.py and sync.sh so both agree. Paths are relative to the repository root.
"""

import fnmatch

# Stays English: the hidden developer screens (spec §3), demo scenes and stubs (their content stands in for user data)
# and the E2E drivers, probes and fixtures. Matched against the file name.
ENGLISH_FILES = (
    "AgentEvalView.swift", "Lab*.swift", "RunestoneLab.swift", "BackgroundSpike*.swift", "FrameworkProbe*.swift",
    "*Demo*.swift", "Stub*.swift", "Fixture*.swift", "*E2E*.swift", "*Probe*.swift", "*Verdict.swift", "Gate0.swift",
    "PackageBuildCheck.swift",
)

APP_ROOTS = ("host/Sources", "host/ActivityUI", "host/OnDeviceSwiftActivity/Sources", "host/Shared")
PACKAGE_ROOT = "host/EditRunKit/Sources/EditRunKit"
ROOTS = (*APP_ROOTS, PACKAGE_ROOT)

_UI = "host/Sources/UI/"
_H3_FOLDERS = ("Settings", "SDK", "Import", "Project", "Welcome", "WhatsNew")


def in_scope(path):
    name = path.rsplit("/", 1)[-1]
    return not any(fnmatch.fnmatchcase(name, pattern) for pattern in ENGLISH_FILES)


def is_package(path):
    return path.startswith("host/EditRunKit/")


def owner(path):
    """The conversion step that owns a file (docs/plans/2026-12-22-localization.md)."""
    if is_package(path):
        return "H1"
    if not path.startswith(_UI):
        return "H2"
    rest = path[len(_UI):]
    folder, _, name = rest.rpartition("/")
    if folder:
        return "H3" if folder.split("/")[0] in _H3_FOLDERS else "H6"
    if name == "DiagnosticsView.swift":
        return "H6"
    return "H4" if "A" <= name[0] <= "D" else "H5"
