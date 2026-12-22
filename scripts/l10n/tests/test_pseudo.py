"""Tests for scripts/l10n/pseudo.py."""

import importlib.util
import pathlib
import unittest

_SPEC = importlib.util.spec_from_file_location("l10n_pseudo", pathlib.Path(__file__).resolve().parents[1] / "pseudo.py")
pseudo = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(pseudo)


def unit(value):
    return {"stringUnit": {"state": "translated", "value": value}}


def translate(entry, key="Save", table="Localizable"):
    catalog = {"sourceLanguage": "en", "strings": {key: entry}, "version": "1.0"}
    return pseudo.pseudo_catalog(catalog, table)["strings"].get(key, {}).get("localizations", {}).get("en-XA")


class PseudoTests(unittest.TestCase):
    def test_a_key_without_an_english_value_is_wrapped_itself(self):
        self.assertEqual(translate({}), unit("⟦Save⟧"))

    def test_an_english_value_wins_over_the_key_and_placeholders_survive(self):
        entry = {"localizations": {"en": unit("%lld of %@")}}
        self.assertEqual(translate(entry), unit("⟦%lld of %@⟧"))

    def test_every_plural_case_is_wrapped(self):
        entry = {"localizations": {"en": {"variations": {"plural": {"one": unit("%lld file"),
                                                                   "other": unit("%lld files")}}}}}
        self.assertEqual(translate(entry), {"variations": {"plural": {"one": unit("⟦%lld file⟧"),
                                                                      "other": unit("⟦%lld files⟧")}}})

    def test_with_substitutions_only_the_outer_sentence_is_wrapped(self):
        substitutions = {"n": {"argNum": 1, "formatSpecifier": "lld",
                               "variations": {"plural": {"other": unit("%arg files")}}}}
        entry = {"localizations": {"en": {**unit("%#@n@ left"), "substitutions": substitutions}}}
        self.assertEqual(translate(entry), {**unit("⟦%#@n@ left⟧"), "substitutions": substitutions})

    def test_every_phrase_of_a_string_set_is_wrapped(self):
        entry = {"localizations": {"en": {"stringSet": {"state": "translated", "values": ["Open x", "Run x"]}}}}
        self.assertEqual(translate(entry, table="AppShortcuts")["stringSet"]["values"], ["⟦Open x⟧", "⟦Run x⟧"])

    def test_text_marked_not_to_translate_is_left_out(self):
        self.assertIsNone(translate({"shouldTranslate": False}))

    def test_an_info_plist_key_without_a_value_is_left_out(self):
        # The key is the plist key itself, not text: showing it wrapped would replace the real usage string.
        self.assertIsNone(translate({}, key="NSCameraUsageDescription", table="InfoPlist"))

    def test_the_input_is_not_changed(self):
        catalog = {"sourceLanguage": "en", "strings": {"Save": {}}, "version": "1.0"}
        pseudo.pseudo_catalog(catalog, "Localizable")
        self.assertEqual(catalog["strings"], {"Save": {}})


if __name__ == "__main__":
    unittest.main()
