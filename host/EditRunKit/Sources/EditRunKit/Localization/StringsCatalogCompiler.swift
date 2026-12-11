import Foundation

/// Why a string catalog can't be compiled. Both cases name the file, so the build shows them like a compile error.
public enum CatalogError: Error, Equatable, LocalizedError {
    case malformed(file: String, reason: String)
    case unsupported(key: String, file: String)

    public var errorDescription: String? {
        switch self {
        case .malformed(let file, let reason): "\(file) isn't a valid string catalog: \(reason)"
        case .unsupported(let key, let file):
            "\(file): \"\(key)\" uses a device variation, which isn't supported. Use a plain string or a plural variation instead."
        }
    }

    /// The file the error is about, as the catalog's path in `Assets/`.
    public var file: String {
        switch self {
        case .malformed(let file, _), .unsupported(_, let file): file
        }
    }
}

/// A `.xcstrings` catalog as the `.strings` and `.stringsdict` tables of each language.
public struct CompiledCatalog: Equatable, Sendable {
    public struct Tables: Equatable, Sendable {
        /// A plist dictionary of the plain strings (possibly empty).
        public let strings: Data
        /// Present only when some key has plural variations or substitutions.
        public let stringsdict: Data?
    }

    public let sourceLanguage: String
    public let perLanguage: [String: Tables]
}

/// Compiles Xcode's String Catalog format to the tables Foundation reads at run time. Pure Foundation, so it runs inside
/// the assembler on device. It supports `stringUnit` values and `plural` variations (also inside `substitutions`); a
/// `device` variation is rejected. A key with no usable value in a language is left out of that language's tables, so
/// the lookup falls back to the development language as on a normal build.
public enum StringsCatalogCompiler {
    private static let pluralCategories: Set<String> = ["zero", "one", "two", "few", "many", "other"]

    public static func compile(_ data: Data, path: String) throws(CatalogError) -> CompiledCatalog {
        func fail(_ reason: String) -> CatalogError { .malformed(file: path, reason: reason) }
        let root: Any
        do { root = try JSONSerialization.jsonObject(with: data) } catch {
            throw fail((error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String ?? error.localizedDescription)
        }
        guard let catalog = root as? [String: Any] else { throw fail("the top level must be an object") }
        guard let source = catalog["sourceLanguage"] as? String, !source.isEmpty else { throw fail("\"sourceLanguage\" is missing") }
        guard isLanguageCode(source) else { throw fail("\"\(source)\" isn't a language code") }
        guard let entries = catalog["strings"] as? [String: Any] else { throw fail("\"strings\" is missing or isn't an object") }

        var plain: [String: [String: String]] = [source: [:]]
        var plurals: [String: [String: [String: Any]]] = [:]
        for key in entries.keys.sorted() {
            guard let entry = entries[key] as? [String: Any] else { throw fail("\"\(key)\" isn't an object") }
            guard let localizations = entry["localizations"] as? [String: Any] else { continue }
            for language in localizations.keys.sorted() {
                guard isLanguageCode(language) else { throw fail("\"\(language)\" isn't a language code") }
                guard let localization = localizations[language] as? [String: Any] else { throw fail("\"\(key)\" in \(language) isn't an object") }
                switch try Localization.read(localization, key: key, language: language, file: path) {
                case .text(let value): plain[language, default: [:]][key] = value
                case .table(let table): plurals[language, default: [:]][key] = table
                case nil: break
                }
            }
        }
        let languages = Set(plain.keys).union(plurals.keys)
        var tables: [String: CompiledCatalog.Tables] = [:]
        for language in languages {
            var dictionary: Data?
            if let entries = plurals[language] { dictionary = try serialize(entries, path: path) }
            tables[language] = CompiledCatalog.Tables(strings: try serialize(plain[language] ?? [:], path: path), stringsdict: dictionary)
        }
        return CompiledCatalog(sourceLanguage: source, perLanguage: tables)
    }

    /// Language codes become `<code>.lproj` folder names, so only `en`, `pt-BR`, `zh-Hans`, `es_419` shapes pass.
    private static func isLanguageCode(_ code: String) -> Bool {
        code.count <= 32 && code.range(of: #"^[A-Za-z0-9]+([-_][A-Za-z0-9]+)*$"#, options: .regularExpression) != nil
    }

    private static func serialize(_ dictionary: [String: Any], path: String) throws(CatalogError) -> Data {
        do { return try PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0) } catch {
            throw .malformed(file: path, reason: error.localizedDescription)
        }
    }

    /// One key in one language: a string for `.strings`, or the entry for `.stringsdict`.
    private enum Localization {
        case text(String)
        case table([String: Any])

        static func read(_ localization: [String: Any], key: String, language: String, file: String) throws(CatalogError) -> Localization? {
            func fail(_ reason: String) -> CatalogError { .malformed(file: file, reason: "\"\(key)\" in \(language): \(reason)") }
            if let substitutions = localization["substitutions"] as? [String: Any], !substitutions.isEmpty {
                guard let format = try stringValue(localization["stringUnit"], key: key, file: file) else {
                    throw fail("a string with substitutions needs a \"stringUnit\" value naming them")
                }
                return .table(try substitutionTable(format: format, substitutions: substitutions, key: key, language: language, file: file))
            }
            if let variations = localization["variations"] as? [String: Any] {
                if variations["device"] != nil { throw .unsupported(key: key, file: file) }
                guard let plural = variations["plural"] as? [String: Any] else {
                    throw fail("only plural variations are supported (found \(variations.keys.sorted().joined(separator: ", ")))")
                }
                let variable = try pluralVariable(plural, key: key, language: language, file: file)
                return .table(["NSStringLocalizedFormatKey": "%#@arg@", "arg": variable])
            }
            return try stringValue(localization["stringUnit"], key: key, file: file).map(Localization.text)
        }

        /// The value of a `stringUnit`, nil when it has none (a `state: "new"` placeholder).
        private static func stringValue(_ unit: Any?, key: String, file: String) throws(CatalogError) -> String? {
            guard let unit else { return nil }
            guard let dictionary = unit as? [String: Any] else { throw .malformed(file: file, reason: "\"\(key)\": \"stringUnit\" isn't an object") }
            guard let value = dictionary["value"] as? String, !(value.isEmpty && dictionary["state"] as? String == "new") else { return nil }
            return value
        }

        /// A `%#@name@` plural variable: the rule type, the value's format specifier, and a string per plural category.
        private static func pluralVariable(_ cases: [String: Any], key: String, language: String, file: String,
                                           specifier: String? = nil) throws(CatalogError) -> [String: Any] {
            func fail(_ reason: String) -> CatalogError { .malformed(file: file, reason: "\"\(key)\" in \(language): \(reason)") }
            var forms: [String: String] = [:]
            for category in cases.keys.sorted() {
                guard pluralCategories.contains(category) else { throw fail("\"\(category)\" isn't a plural category") }
                guard let form = cases[category] as? [String: Any] else { throw fail("the \(category) case isn't an object") }
                if (form["variations"] as? [String: Any])?["device"] != nil { throw .unsupported(key: key, file: file) }
                guard let value = try stringValue(form["stringUnit"], key: key, file: file) else { continue }
                forms[category] = value
            }
            guard forms["other"] != nil else { throw fail("a plural needs an \"other\" case with a value") }
            // The substitution's own specifier when it has one; otherwise what the strings use; else a 64-bit integer.
            let valueType = specifier ?? forms.values.lazy.compactMap(formatSpecifier).first ?? "lld"
            var variable: [String: Any] = ["NSStringFormatSpecTypeKey": "NSStringPluralRuleType", "NSStringFormatValueTypeKey": valueType]
            for (category, value) in forms { variable[category] = value.replacingOccurrences(of: "%arg", with: "%\(valueType)") }
            return variable
        }

        /// A format with several plural variables, each its own substitution. `argNum` pins the variable to an
        /// argument position, which is how a translation reorders them.
        private static func substitutionTable(format: String, substitutions: [String: Any], key: String, language: String,
                                              file: String) throws(CatalogError) -> [String: Any] {
            func fail(_ reason: String) -> CatalogError { .malformed(file: file, reason: "\"\(key)\" in \(language): \(reason)") }
            var table: [String: Any] = [:]
            var positionalFormat = format
            for name in substitutions.keys.sorted() {
                guard let substitution = substitutions[name] as? [String: Any] else { throw fail("substitution \"\(name)\" isn't an object") }
                guard let variations = substitution["variations"] as? [String: Any] else { throw fail("substitution \"\(name)\" has no variations") }
                if variations["device"] != nil { throw .unsupported(key: key, file: file) }
                guard let plural = variations["plural"] as? [String: Any] else { throw fail("substitution \"\(name)\" needs a plural variation") }
                let specifier = (substitution["formatSpecifier"] as? String) ?? "lld"
                table[name] = try pluralVariable(plural, key: key, language: language, file: file, specifier: specifier)
                if let position = substitution["argNum"] as? Int {
                    positionalFormat = positionalFormat.replacingOccurrences(of: "%#@\(name)@", with: "%\(position)$#@\(name)@")
                }
            }
            table["NSStringLocalizedFormatKey"] = positionalFormat
            return table
        }

        /// The conversion in the first `%…` specifier of a string (`lld` for `%lld`, `d` for `%d`), skipping `%%`.
        private static func formatSpecifier(in text: String) -> String? {
            let pattern = #"(?<!%)%(?:\d+\$)?[-+ 0#]*\d*(?:\.\d+)?(l{0,2}[dDiuUxXoOfeEgG@])"#
            guard let match = text.range(of: pattern, options: .regularExpression) else { return nil }
            let found = String(text[match])
            return found.drop { $0 == "%" || $0.isNumber || "$-+ 0#.".contains($0) }.description
        }
    }
}
