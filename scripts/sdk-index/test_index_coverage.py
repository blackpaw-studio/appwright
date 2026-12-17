"""Every committed SDK index must carry the files `import CommonCrypto` / `import CryptoKit` / `import libxml2` need.

Issue #6: the slice is built from files traced during sample compiles, and no sample imported those
modules, so on device `import CommonCrypto` failed with "no such module". This reads the committed
indexes only (no Apple content, no network).

Run: python3 -I -m unittest discover -s scripts/sdk-index -p test_index_coverage.py
"""
import json
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
SDK_INDEXES = sorted(p for p in HERE.glob("iphoneos-*.json") if not p.stem.endswith("-testing"))

CRYPTOKIT = "System/Library/Frameworks/CryptoKit.framework"
REQUIRED = {
    "CommonCrypto": [
        "usr/include/CommonCrypto/module.modulemap",
        "usr/include/CommonCrypto/CommonCrypto.h",
        "usr/include/CommonCrypto/CommonDigest.h",
    ],
    "libxml2": [
        "usr/include/libxml2/module.modulemap",
        "usr/include/libxml/module.modulemap",
        "usr/include/libxml2/libxml/tree.h",
        "usr/lib/libxml2.tbd",
    ],
    # The compiler loads the swiftinterface; the .tbd is the link input for SHA256.hash & co.
    "CryptoKit": [
        f"{CRYPTOKIT}/CryptoKit.tbd",
        f"{CRYPTOKIT}/Modules/CryptoKit.swiftmodule/arm64e-apple-ios.swiftinterface",
    ],
}


def index_paths(path: Path) -> set[str]:
    return {e["path"] for e in json.loads(path.read_text())["entries"]}


class IndexCoverageTests(unittest.TestCase):
    def test_there_are_indexes_to_check(self):
        self.assertTrue(SDK_INDEXES, "no committed iphoneos-<ver>.json found")

    def test_every_sdk_index_has_the_crypto_modules(self):
        for index in SDK_INDEXES:
            paths = index_paths(index)
            for module, required in REQUIRED.items():
                for rel in required:
                    with self.subTest(index=index.name, module=module, path=rel):
                        self.assertTrue(rel in paths, f"{index.name} lacks {rel}")


if __name__ == "__main__":
    unittest.main()
