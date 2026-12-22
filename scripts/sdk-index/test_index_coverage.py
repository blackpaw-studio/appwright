"""Every committed SDK index must carry the files `import CommonCrypto` / `import CryptoKit` / `import libxml2` / `import AppIntents` & co. need.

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


# Issue #10: broad framework coverage. Every one needs its link input (.tbd) and a compile input: a Swift
# framework its swiftinterface, a C/ObjC one its modulemap. Overlays are the `_A_B` cross-import frameworks.
FW = "System/Library/Frameworks"
SWIFT_FRAMEWORKS = ["AppIntents", "WidgetKit", "StoreKit", "HealthKit", "ActivityKit", "GameKit", "PDFKit",
                    "_AppIntents_SwiftUI", "_AppIntents_UIKit", "_StoreKit_SwiftUI"]
C_FRAMEWORKS = ["CoreBluetooth", "AppIntentsTypeSupport"]
WIDE = {
    **{f: [f"{FW}/{f}.framework/{f}.tbd",
           f"{FW}/{f}.framework/Modules/{f}.swiftmodule/arm64e-apple-ios.swiftinterface"] for f in SWIFT_FRAMEWORKS},
    **{f: [f"{FW}/{f}.framework/{f}.tbd", f"{FW}/{f}.framework/Modules/module.modulemap",
           f"{FW}/{f}.framework/Headers/{f}.h"] for f in C_FRAMEWORKS},
    "AppIntents crossimports": [f"{FW}/AppIntents.framework/Modules/AppIntents.swiftcrossimport/{o}.swiftoverlay"
                                for o in ("SwiftUI", "UIKit")],
    "UniformTypeIdentifiers": ["usr/lib/swift/libswiftUniformTypeIdentifiers.tbd",
                               "usr/lib/swift/UniformTypeIdentifiers.swiftmodule/arm64e-apple-ios.swiftinterface"],
}


# Issue #16: a modulemap's `link "X"` makes the object autolink -lX, so an index with the modulemap needs usr/lib/libX.tbd.
# Indexes hold hashes, not contents, so this is committed: every `link` line under usr/include in Xcode 27.2's iphoneos
# SDK (`grep -rE '^\s*link ' usr/include --include='*.modulemap'`). Re-run that on a new SDK.
AUTOLINKS = {
    "usr/include/zlib.modulemap": "z",
    "usr/include/SQLite3.modulemap": "sqlite3",
    "usr/include/unicode.modulemap": "icucore",
    "usr/include/AppleTextureEncoder.modulemap": "ate",
    "usr/include/compression.modulemap": "compression",
    "usr/include/libxml/module.modulemap": "xml2",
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

    def test_every_sdk_index_has_the_wide_framework_set(self):
        for index in SDK_INDEXES:
            paths = index_paths(index)
            for module, required in WIDE.items():
                for rel in required:
                    with self.subTest(index=index.name, module=module, path=rel):
                        self.assertTrue(rel in paths, f"{index.name} lacks {rel}")

    def test_every_autolinked_library_has_its_stub(self):
        for index in SDK_INDEXES:
            paths = index_paths(index)
            for modulemap, lib in AUTOLINKS.items():
                with self.subTest(index=index.name, lib=lib):
                    self.assertIn(modulemap, paths, f"{index.name} lacks {modulemap}")
                    self.assertTrue(f"usr/lib/lib{lib}.tbd" in paths,
                                    f'{index.name}: {modulemap} says link "{lib}" but lacks usr/lib/lib{lib}.tbd')


if __name__ == "__main__":
    unittest.main()
