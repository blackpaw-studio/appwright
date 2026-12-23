"""Fixture tests for scripts/l10n/lint.py."""

import contextlib
import importlib.util
import io
import pathlib
import tempfile
import textwrap
import unittest

_SPEC = importlib.util.spec_from_file_location(
    "l10n_lint", pathlib.Path(__file__).resolve().parents[1] / "lint.py")
lint = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(lint)


def view(body):
    return "import SwiftUI\n" + textwrap.dedent(body)


APP = "host/Sources/UI/View.swift"
PACKAGE = "host/EditRunKit/Sources/EditRunKit/View.swift"


def rules(source, path=PACKAGE, **options):
    options["path"] = path
    return [violation.rule for violation in lint.lint(source, **options)]


class UITextTests(unittest.TestCase):
    def test_flags_a_string_variable_in_each_kind_of_call(self):
        calls = [
            "Text(title)",
            "Label(title, systemImage: \"key\")",
            "Button(title) { save() }",
            "content.navigationTitle(title)",
            "content.accessibilityLabel(title)",
            "content.accessibilityHint(row.hint)",
            "content.accessibilityValue(value)",
            "content.alert(title, isPresented: $shown) {}",
            "content.confirmationDialog(confirmation?.title ?? \"\", isPresented: $shown) {}",
            "Section(group.title) {}",
            "TextField(placeholder, text: $draft)",
            "content.searchable(text: $query, prompt: hint)",
        ]
        for call in calls:
            with self.subTest(call):
                self.assertEqual(rules(view(call)), ["non-literal"])

    def test_flags_text_built_in_code(self):
        calls = [
            "Text(\"Changed \" + name)",
            "content.accessibilityLabel([verb, name].joined(separator: \", \"))",
            "Text(isThinking ? String(localized: \"Thinking\", bundle: .module) : status)",
            "Text(message ?? \"\")",
        ]
        for call in calls:
            with self.subTest(call):
                self.assertEqual(rules(view(call)), ["non-literal"])

    def test_accepts_verbatim_the_marker_and_text_localized_in_place(self):
        calls = [
            "Text(verbatim: file.name)",
            "Text(row.title) // l10n: AgentLogPresentation",
            "Button(kind.actionTitle, role: .destructive) {} // l10n: Confirmation",
            "Text(\"Save\", bundle: .module)",
            "Text(isOpen ? \"Hide\" : \"Show\", bundle: .module)",
            "Text(\"Request \\(number) · Now\", bundle: .module)",
            "Text(date, style: .time)",
            "Button(String(localized: \"Save\", bundle: .module)) {}",
            "content.accessibilityLabel(Text(\"Send\", bundle: .module))",
            "content.accessibilityHint(more ? String(localized: \"Hides\", bundle: .module) : \"\")",
            "Button(action: save) { Image(systemName: \"key\") }",
            "Button(role: .close) { dismiss() }",
            "ProgressView()",
        ]
        for call in calls:
            with self.subTest(call):
                self.assertEqual(rules(view(call)), [])

    def test_a_marker_without_a_source_does_not_count(self):
        self.assertEqual(rules(view("Text(title) // l10n:")), ["non-literal"])

    def test_reports_the_line_of_a_call_spread_over_several(self):
        source = view("""\
            content
                .alert(
                    title,
                    isPresented: $shown) {}
            """)
        self.assertEqual([v.line for v in lint.lint(source, APP)], [3])

    def test_ignores_comments_strings_and_files_without_swiftui(self):
        self.assertEqual(rules(view("""\
            // Text(title)
            /* Button(title) /* nested */ Text(title) */
            let template = \"\"\"
                Text(title)
                \"\"\"
            let raw = #"Text(title) \\(x)"#
            """)), [])
        self.assertEqual(rules("let a = Text(title)"), [])
        self.assertEqual(rules("let t = \"\"\"\nimport SwiftUI\nText(title)\n\"\"\""), [])

    def test_sees_calls_inside_an_interpolation(self):
        self.assertEqual(rules(view("let s = \"a \\(Text(title)) b\"")), ["non-literal"])


class BundleTests(unittest.TestCase):
    def test_flags_localized_calls_that_would_read_the_app_bundle(self):
        calls = [
            "Text(\"Save\")",
            "Text(\"Save\", bundle: .main)",
            "Button(\"Save\") {}",
            "content.navigationTitle(\"Chats\")",
            "Text(isOpen ? \"Hide\" : \"Show\")",
            "let s = String(localized: \"Save\")",
            "let r = LocalizedStringResource(\"Save\")",
            "let s = NSLocalizedString(\"Save\", comment: \"\")",
        ]
        for call in calls:
            with self.subTest(call):
                self.assertEqual(rules(view(call)), ["no-bundle"])

    def test_applies_outside_views_too(self):
        self.assertEqual(rules("let s = String(localized: \"Save\")"), ["no-bundle"])

    def test_accepts_calls_that_name_the_module_bundle_or_take_a_resource(self):
        calls = [
            "let s = String(localized: \"Save\", bundle: .module)",
            "let r = LocalizedStringResource(\"Save\", bundle: .atURL(Bundle.module.bundleURL))",
            "let s = String(localized: resource)",
        ]
        for call in calls:
            with self.subTest(call):
                self.assertEqual(rules(call), [])

    def test_an_app_target_needs_no_bundle(self):
        self.assertEqual(rules(view("Text(\"Save\")\nButton(\"Go\") {}\nString(localized: \"x\")"), path=APP), [])


class PluralTests(unittest.TestCase):
    def test_flags_hand_built_plurals_even_inside_an_interpolation(self):
        for code in ["n == 1 ? \"1 byte\" : \"\\(n) bytes\"",
                     "\"\\(n) error\\(n == 1 ? \"\" : \"s\")\"",
                     "n != 1 ? \"files\" : \"file\""]:
            with self.subTest(code):
                self.assertEqual(rules("let s = " + code), ["plural"])

    def test_ignores_comparisons_that_do_not_choose_text(self):
        self.assertEqual(rules("let a = bit == 1 ? 0xED : 0\n// n == 1 ? \"file\" : \"files\""), [])

    def test_listed_files_may_use_the_pattern(self):
        source = "let s = n == 1 ? \"%#@value@\" : \"other\""
        compiler = "host/EditRunKit/Sources/EditRunKit/Localization/StringsCatalogCompiler.swift"
        self.assertEqual(rules(source, path=compiler), [])
        self.assertEqual(rules(source), ["plural"])


class ScopeTests(unittest.TestCase):
    def test_each_path_belongs_to_the_step_that_owns_it(self):
        owners = {
            "host/EditRunKit/Sources/EditRunKit/SDK/SDKChoices.swift": "H1",
            "host/Sources/BuildService.swift": "H2",
            "host/Sources/Runtime/GuestLauncher.swift": "H2",
            "host/ActivityUI/AgentActivityLayouts.swift": "H2",
            "host/OnDeviceSwiftActivity/Sources/AgentLiveActivity.swift": "H2",
            "host/Sources/UI/Settings/KeyScreen.swift": "H3",
            "host/Sources/UI/WhatsNew/WhatsNewViews.swift": "H3",
            "host/Sources/UI/AssetsSheet.swift": "H4",
            "host/Sources/UI/DiagnosticsView.swift": "H6",
            "host/Sources/UI/EditIconSheet.swift": "H5",
            "host/Sources/UI/TestsSheet.swift": "H5",
        }
        for path, owner in owners.items():
            with self.subTest(path):
                self.assertEqual(lint.scope.owner(path), owner)

    def test_developer_screens_demos_and_test_drivers_are_out_of_scope(self):
        for name in ["UI/AgentEvalView.swift", "UI/LabView.swift", "RunestoneLab.swift", "UI/UIDemo+Import.swift",
                     "UI/AgentCheckDemo.swift", "Agent/AgentChatDemo+Review.swift", "PreviewE2E+Pane.swift",
                     "Background/BackgroundSpikeView.swift", "Diagnostics/FrameworkProbeView.swift",
                     "UI/StubProjectBuilder.swift", "Gate0.swift"]:
            with self.subTest(name):
                self.assertFalse(lint.scope.in_scope("host/Sources/" + name))

    def test_screens_every_user_sees_are_in_scope(self):
        for name in ["UI/DiagnosticsView.swift", "UI/Settings/DeveloperView.swift", "Preview/PreviewStates.swift"]:
            with self.subTest(name):
                self.assertTrue(lint.scope.in_scope("host/Sources/" + name))


class CommandTests(unittest.TestCase):
    def run_lint(self, files):
        with tempfile.TemporaryDirectory() as root:
            for name, source in files.items():
                path = pathlib.Path(root, name)
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(source)
            output = io.StringIO()
            with contextlib.redirect_stdout(output):
                status = lint.main(["--root", root, "host"])
            return status, output.getvalue()

    def test_lists_each_violation_and_counts_them_per_owner(self):
        status, output = self.run_lint({
            "host/Sources/UI/AssetsSheet.swift": view("Text(title)\nText(\"Save\")\n"),
            "host/EditRunKit/Sources/EditRunKit/Model.swift": "let s = String(localized: \"x\")\n",
            "host/Sources/UI/UIDemo.swift": view("Text(title)\n"),
        })
        self.assertEqual(status, 1)
        self.assertIn("host/Sources/UI/AssetsSheet.swift:2: non-literal", output)
        self.assertIn("H4: 1", output)
        self.assertIn("H1: 1", output)
        self.assertNotIn("UIDemo", output)

    def test_succeeds_on_a_clean_tree(self):
        status, output = self.run_lint({"host/Sources/A.swift": view("Text(verbatim: name)\n")})
        self.assertEqual((status, output), (0, ""))

    def test_a_path_that_does_not_exist_is_an_error(self):
        with contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(lint.main(["--root", "/nonexistent", "host"]), 2)


if __name__ == "__main__":
    unittest.main()
