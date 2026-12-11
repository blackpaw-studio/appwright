import Testing
import Foundation
@testable import EditRunKit

private func catalogFixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "xcstrings", subdirectory: "Fixtures/Catalogs"))
    return try Data(contentsOf: url)
}

private func compiled(_ name: String) throws -> CompiledCatalog {
    try StringsCatalogCompiler.compile(catalogFixture(name), path: "\(name).xcstrings")
}

private func dictionary(_ data: Data?) throws -> [String: Any] {
    let data = try #require(data)
    return try #require(try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any])
}

private func strings(_ catalog: CompiledCatalog, _ language: String) throws -> [String: String] {
    let table = try dictionary(catalog.perLanguage[language]?.strings)
    return try #require(table as? [String: String])
}

@Suite struct StringsCatalogCompilerTests {
    @Test func simpleStringUnits() throws {
        let catalog = try compiled("simple")
        #expect(catalog.sourceLanguage == "en")
        #expect(catalog.perLanguage.keys.sorted() == ["en", "fr"])
        #expect(try strings(catalog, "en") == ["greeting": "Hello", "quote \"it\"": "Say \"hi\"\nthen leave"])
        #expect(try strings(catalog, "fr") == ["greeting": "Bonjour"])
        #expect(catalog.perLanguage["en"]?.stringsdict == nil)
    }

    @Test func pluralsEmitStringsdict() throws {
        let catalog = try compiled("plurals")
        #expect(try strings(catalog, "en") == ["title": "Items"], "a plural key lives in the stringsdict only")
        let table = try dictionary(catalog.perLanguage["fr"]?.stringsdict)
        let entry = try #require(table["items.count"] as? [String: Any])
        #expect(entry["NSStringLocalizedFormatKey"] as? String == "%#@arg@")
        let arg = try #require(entry["arg"] as? [String: String])
        #expect(arg == ["NSStringFormatSpecTypeKey": "NSStringPluralRuleType", "NSStringFormatValueTypeKey": "lld",
                        "one": "%lld élément", "other": "%lld éléments"])
    }

    @Test func substitutionPlurals() throws {
        let catalog = try compiled("substitutions")
        #expect(try strings(catalog, "en").isEmpty)
        let table = try dictionary(catalog.perLanguage["en"]?.stringsdict)
        let entry = try #require(table["summary"] as? [String: Any])
        #expect(entry["NSStringLocalizedFormatKey"] as? String == "%1$#@files@ in %2$#@folders@")
        let files = try #require(entry["files"] as? [String: String])
        #expect(files == ["NSStringFormatSpecTypeKey": "NSStringPluralRuleType", "NSStringFormatValueTypeKey": "lld",
                          "one": "%lld file", "other": "%lld files"])
        let folders = try #require(entry["folders"] as? [String: String])
        #expect(folders["one"] == "%lld folder" && folders["other"] == "%lld folders")
    }

    @Test func missingTranslationOmitted() throws {
        let catalog = try compiled("missing")
        #expect(try strings(catalog, "fr") == ["both": "Les deux"])
        #expect(try strings(catalog, "en") == ["both": "Both", "englishOnly": "English only", "untranslated": "Todo"])
    }

    @Test func newStateWithoutValueSkipped() throws {
        let catalog = try compiled("missing")
        #expect(try strings(catalog, "fr")["untranslated"] == nil)
        #expect(catalog.perLanguage["de"] == nil, "a language with nothing to say gets no tables")
    }

    @Test func deviceVariationRejectedNamingKeyAndFile() throws {
        let error = #expect(throws: CatalogError.self) {
            try StringsCatalogCompiler.compile(catalogFixture("device"), path: "Menus/Localizable.xcstrings")
        }
        #expect(error == .unsupported(key: "tapHint", file: "Menus/Localizable.xcstrings"))
        let message = error?.errorDescription ?? ""
        #expect(message.contains("tapHint") && message.contains("Menus/Localizable.xcstrings") && message.contains("device"))
    }

    @Test func malformedJSONNamesFileAndReason() throws {
        let error = #expect(throws: CatalogError.self) {
            try StringsCatalogCompiler.compile(catalogFixture("malformed"), path: "Localizable.xcstrings")
        }
        guard case .malformed(let file, let reason)? = error else { Issue.record("expected malformed, got \(String(describing: error))"); return }
        #expect(file == "Localizable.xcstrings")
        #expect(!reason.isEmpty)
    }

    @Test(arguments: [
        #"[]"#, #"{"strings": {}}"#, #"{"sourceLanguage": "en"}"#, #"{"sourceLanguage": "en", "strings": []}"#,
        #"{"sourceLanguage": "en", "strings": {"k": {"localizations": {"en": {"variations": {"plural": {"several": {"stringUnit": {"value": "x"}}}}}}}}}"#,
    ])
    func wrongShapesAreMalformed(json: String) {
        let error = #expect(throws: CatalogError.self) { try StringsCatalogCompiler.compile(Data(json.utf8), path: "x.xcstrings") }
        guard case .malformed(let file, _)? = error else { Issue.record("expected malformed for \(json)"); return }
        #expect(file == "x.xcstrings")
    }

    /// The output has to work the way Foundation reads it, not just parse as a plist.
    @Test func pluralResolvesThroughBundle() throws {
        let lproj = try writeLproj(for: compiled("plurals"), language: "en")
        let bundle = try #require(Bundle(url: lproj))
        let format = bundle.localizedString(forKey: "items.count", value: "MISSING", table: nil)
        let english = Locale(identifier: "en")
        #expect(String(format: format, locale: english, arguments: [1 as Int]) == "1 item")
        #expect(String(format: format, locale: english, arguments: [2 as Int]) == "2 items")
        #expect(bundle.localizedString(forKey: "title", value: "MISSING", table: nil) == "Items")
    }

    @Test func substitutionsResolveThroughBundleInArgumentOrder() throws {
        let lproj = try writeLproj(for: compiled("substitutions"), language: "en")
        let bundle = try #require(Bundle(url: lproj))
        let format = bundle.localizedString(forKey: "summary", value: "MISSING", table: nil)
        #expect(String(format: format, locale: Locale(identifier: "en"), arguments: [1 as Int, 3 as Int]) == "1 file in 3 folders")
    }

    private func writeLproj(for catalog: CompiledCatalog, language: String) throws -> URL {
        let lproj = FileManager.default.temporaryDirectory.appendingPathComponent("Catalog-\(UUID().uuidString)/\(language).lproj")
        try FileManager.default.createDirectory(at: lproj, withIntermediateDirectories: true)
        let tables = try #require(catalog.perLanguage[language])
        try tables.strings.write(to: lproj.appendingPathComponent("Localizable.strings"))
        try tables.stringsdict?.write(to: lproj.appendingPathComponent("Localizable.stringsdict"))
        return lproj
    }
}
