"""Tests for scripts/l10n/check-infoplist.py."""

import importlib.util
import pathlib
import textwrap
import unittest

_SPEC = importlib.util.spec_from_file_location(
    "l10n_infoplist", pathlib.Path(__file__).resolve().parents[1] / "check-infoplist.py")
check = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(check)

PROJECT = textwrap.dedent("""\
    name: X
    targets:
      App:
        type: application
        info:
          properties:
            CFBundleDisplayName: $(NAME)
            # A comment.
            NSCameraUsageDescription: Uses the camera.
            NSFaceIDUsageDescription: "Uses Face ID: when asked."
      Extension:
        info:
          properties:
            NSCameraUsageDescription: The extension uses the camera.
    """)


def catalog(**values):
    return {"sourceLanguage": "en", "strings": {
        key: {"localizations": {"en": {"stringUnit": {"state": "translated", "value": value}}}}
        for key, value in values.items()}}


class InfoPlistTests(unittest.TestCase):
    def test_reads_the_usage_strings_of_one_target(self):
        self.assertEqual(check.usage_strings(PROJECT, "App"),
                         {"NSCameraUsageDescription": "Uses the camera.",
                          "NSFaceIDUsageDescription": "Uses Face ID: when asked."})
        self.assertEqual(check.usage_strings(PROJECT, "Extension"),
                         {"NSCameraUsageDescription": "The extension uses the camera."})

    def test_a_matching_catalog_has_no_problems(self):
        self.assertEqual(check.differences({"NSCameraUsageDescription": "A"}, catalog(NSCameraUsageDescription="A")), [])

    def test_reports_missing_extra_and_changed_entries(self):
        problems = check.differences({"NSCameraUsageDescription": "A", "NSContactsUsageDescription": "B"},
                                     catalog(NSCameraUsageDescription="old", NSMotionUsageDescription="C"))
        self.assertEqual(problems, [
            "NSCameraUsageDescription: English is 'old', project.yml says 'A'",
            "NSContactsUsageDescription: missing from the catalog",
            "NSMotionUsageDescription: not in project.yml",
        ])

    def test_a_target_without_usage_strings_is_an_error(self):
        with self.assertRaises(ValueError):
            check.usage_strings(PROJECT, "Nope")


if __name__ == "__main__":
    unittest.main()
