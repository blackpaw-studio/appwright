"""build_verify.sh picks the --from-index release: the requested version's own index when committed, else the pin.

A forced `--version 27.2` run must plan from iphoneos-27.2.json, not the pinned 27.3, or every file 27.3 added shows
up as "missing" and every changed one as "changed". Stub build_all.py and pins.py record the arguments; no network.

Run: python3 -I -m unittest discover -s scripts/sdk-index
"""
import json
import shutil
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent


class BuildVerifyFromIndexTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.si = self.root / "scripts/sdk-index"
        self.si.mkdir(parents=True)
        shutil.copy(HERE / "build_verify.sh", self.si / "build_verify.sh")
        (self.si / "pins.py").write_text("print('iphoneos-27.3')\n")
        (self.si / "build_all.py").write_text(
            "import sys; open(sys.argv[sys.argv.index('--out-dir') + 1] + '.args', 'w').write(' '.join(sys.argv[1:]))\n"
            "sys.exit(7)\n")  # stop after the build stage: only the arguments matter
        (self.si / "extra-paths.txt").write_text("")
        subprocess.run(["git", "init", "-q"], cwd=self.root, check=True)
        self.work = self.root / "work"
        self.work.mkdir()

    def from_index(self, sdk_version, committed):
        for v in committed:
            (self.si / f"iphoneos-{v}.json").write_text("{}")
            (self.si / f"iphoneos-{v}-paths.txt").write_text("")
        (self.work / "detect.json").write_text(json.dumps({"url": "https://x/y.xip", "sdkVersion": sdk_version}))
        subprocess.run(["bash", str(self.si / "build_verify.sh"), str(self.work), "HEAD"], cwd=self.root,
                       capture_output=True, text=True)
        args = (self.work / "out.args").read_text().split()
        return Path(args[args.index("--from-index") + 1]).name, Path(args[args.index("--prev-paths") + 1]).name

    def test_forced_older_version_with_its_own_index_plans_from_it(self):
        self.assertEqual(self.from_index("27.2", ["27.2", "27.3"]), ("iphoneos-27.2.json", "iphoneos-27.2-paths.txt"))

    def test_new_version_without_an_index_plans_from_the_pin(self):
        self.assertEqual(self.from_index("27.4", ["27.3"]), ("iphoneos-27.3.json", "iphoneos-27.3-paths.txt"))


if __name__ == "__main__":
    unittest.main()
