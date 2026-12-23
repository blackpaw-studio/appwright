import Foundation

extension ImportReport {
    /// "3 Swift files, 1 asset, 0 packages".
    public var countsLine: String {
        let sources = String(localized: "\(sourceCount) Swift files", bundle: .module)
        let assets = String(localized: "\(assetCount) assets", bundle: .module)
        let packages = String(localized: "\(packageCount) packages", bundle: .module)
        return String(localized: "\(sources), \(assets), \(packages)", bundle: .module)
    }

    /// Skipped files counted by kind, in kind order, labels capitalized: ("Storyboards and XIBs", 2).
    public var skippedKinds: [(label: String, count: Int)] {
        skippedByKind.sorted { $0.key < $1.key }.map { (label: $0.key.label.prefix(1).uppercased() + $0.key.label.dropFirst(), count: $0.value) }
    }

    /// The whole report as plain text, for the Copy button.
    public var plainText: String {
        var sections = [String(localized: "Imported \(countsLine).", bundle: .module)]
        let brought = carried.map { String(localized: "\($0.file.rawValue) from \($0.source)", bundle: .module, comment: "A project file and the imported file it was made from") }
        if !brought.isEmpty { sections.append(Self.section(String(localized: "Brought in:", bundle: .module, comment: "Heading over the list of files an import copied"), brought)) }
        let keys = droppedKeys.map { "\($0.file.rawValue) \($0.key): \($0.reason.text)" }
        if !keys.isEmpty { sections.append(Self.section(String(localized: "Keys left out:", bundle: .module, comment: "Heading over the property list keys an import did not copy"), keys)) }
        if !renames.isEmpty { sections.append(Self.section(String(localized: "Renamed:", bundle: .module), renames.map { "\($0.from) → \($0.to)" })) }
        let skipped = skippedKinds.map { "\($0.label): \($0.count)" } + skips.map { "\($0.path): \($0.reason.text)" }
        if !skipped.isEmpty { sections.append(Self.section(String(localized: "Skipped:", bundle: .module), skipped)) }
        if !warnings.isEmpty { sections.append(Self.section(String(localized: "Warnings:", bundle: .module), warnings.map(\.text))) }
        return sections.joined(separator: "\n\n")
    }

    private static func section(_ title: String, _ lines: [String]) -> String {
        ([title] + lines.map { "- " + $0 }).joined(separator: "\n")
    }
}
