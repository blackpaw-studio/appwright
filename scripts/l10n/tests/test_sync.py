import json
import pathlib
import shutil
import subprocess
import tempfile
import unittest

SCRIPTS = pathlib.Path(__file__).resolve().parents[1]
CATALOGS = [
    "host/Resources/Localizable.xcstrings",
    "host/ActivityUI/Activity.xcstrings",
    "host/EditRunKit/Sources/EditRunKit/Resources/Localizable.xcstrings",
]
# (project, target, a source that target compiles)
TARGETS = [
    ("OnDeviceSwift", "OnDeviceSwift", "host/Sources/App.swift"),
    ("OnDeviceSwift", "OnDeviceSwiftActivity", "host/OnDeviceSwiftActivity/Sources/Widget.swift"),
    ("EditRunKit", "EditRunKit", "host/EditRunKit/Sources/EditRunKit/Kit.swift"),
]
STALE = json.dumps({"strings": {"Old": {"extractionState": "stale"}}})


class SyncTests(unittest.TestCase):
    """sync.sh over a throwaway checkout, with the build and xcstringstool stubbed."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = pathlib.Path(temp.name).resolve()
        shutil.copytree(SCRIPTS, self.root / "scripts/l10n", ignore=shutil.ignore_patterns("tests", "__pycache__"))
        for catalog in CATALOGS:
            self.write(catalog, STALE)
        self.write("host/EditRunKit/Package.resolved", "{}")
        for project, target, source in TARGETS:
            self.write(source, "")
            data = f"dd/Build/Intermediates.noindex/{project}.build/Debug/{target}.build/Objects-normal/arm64/a.stringsdata"
            self.write(data, json.dumps({"source": str(self.root / source), "tables": {}}))
        for tool in ("xcodegen", "xcodebuild"):
            self.stub(tool, "exit 0")
        self.stub("xcrun", 'echo "$3" >>"$ROOT_DIR/synced.log"')

    def write(self, path, text):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text)

    def stub(self, name, body):
        self.write(f"bin/{name}", f"#!/bin/bash\n{body}\n")
        (self.root / "bin" / name).chmod(0o755)

    def sync(self):
        env = {"PATH": f"{self.root}/bin:/usr/bin:/bin", "ROOT_DIR": str(self.root),
               "DERIVED_DATA": str(self.root / "dd"), "TMPDIR": str(self.root)}
        return subprocess.run(["/bin/bash", str(self.root / "scripts/l10n/sync.sh")],
                              env=env, capture_output=True, text=True)

    def test_a_stale_key_does_not_stop_later_catalogs_from_syncing(self):
        result = self.sync()
        self.assertEqual(result.returncode, 0, result.stderr)
        synced = (self.root / "synced.log").read_text().split()
        self.assertEqual(synced, CATALOGS)


if __name__ == "__main__":
    unittest.main()
