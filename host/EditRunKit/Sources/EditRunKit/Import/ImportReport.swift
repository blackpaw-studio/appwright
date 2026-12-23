import Foundation
import AgentKit

/// What an import did besides copying files one to one: renames, skips and warnings. A clean report is not shown.
public struct ImportReport: Equatable, Sendable {
    public struct Rename: Equatable, Sendable {
        /// The tree path.
        public let from: String
        /// The project name it got.
        public let to: String
        public init(from: String, to: String) { self.from = from; self.to = to }
    }

    public enum SkipReason: Equatable, Sendable {
        case tooLarge(limit: Int)
        case overQuota(limit: Int)
        case wrongContents(expected: String)
        case invalidName
        case invalidContents
        case unreadable
        /// An icon with more pixels than are safe to decode; the value is the longest side allowed.
        case imageTooLarge(side: Int)
        /// An older SwiftPM repo's XCTest files (`LinuxMain.swift`, `import XCTest`): projects test with Swift Testing.
        case swiftPMTestScaffolding

        public var text: String {
            switch self {
            case .tooLarge(let limit): String(localized: "larger than \(AssetSize.label(limit))", bundle: .module, comment: "Why a file was skipped, after its name; the value is a size limit")
            case .overQuota(let limit): String(localized: "the project's assets would pass \(AssetSize.label(limit))", bundle: .module)
            case .wrongContents(let expected): Self.mismatch(expected)
            case .invalidName: String(localized: "its name can't be used in a project", bundle: .module)
            case .invalidContents: String(localized: "its contents aren't valid", bundle: .module)
            case .unreadable: String(localized: "couldn't be read", bundle: .module)
            case .imageTooLarge(let side): String(localized: "larger than \(String(side)) × \(String(side)) pixels", bundle: .module, comment: "Why an image was skipped, after its name; the values are the largest width and height")
            case .swiftPMTestScaffolding:
                String(localized: "it's SwiftPM test scaffolding for XCTest; tests here use Swift Testing", bundle: .module)
            }
        }

        /// A whole phrase for each kind `MagicBytes.expectation` names, so a translation never splices the English noun.
        private static func mismatch(_ expected: String) -> String {
            switch expected {
            case "a PNG": String(localized: "isn't a PNG", bundle: .module)
            case "a JPEG": String(localized: "isn't a JPEG", bundle: .module)
            case "a GIF": String(localized: "isn't a GIF", bundle: .module)
            case "a WebP image": String(localized: "isn't a WebP image", bundle: .module)
            case "a WAV file": String(localized: "isn't a WAV file", bundle: .module)
            case "a HEIC image": String(localized: "isn't a HEIC image", bundle: .module)
            case "an MP4 video": String(localized: "isn't an MP4 video", bundle: .module)
            case "an M4A audio file": String(localized: "isn't an M4A audio file", bundle: .module)
            case "a QuickTime video": String(localized: "isn't a QuickTime video", bundle: .module)
            case "an MP3 file": String(localized: "isn't an MP3 file", bundle: .module)
            case "a CAF audio file": String(localized: "isn't a CAF audio file", bundle: .module)
            case "a PDF": String(localized: "isn't a PDF", bundle: .module)
            default: String(localized: "isn't \(expected)", bundle: .module, comment: "Why a file was skipped, after its name; the value is the expected file type")
            }
        }
    }

    public struct Skip: Equatable, Sendable {
        public let path: String
        public let reason: SkipReason
        public init(path: String, reason: SkipReason) { self.path = path; self.reason = reason }
    }

    /// A repo's file that became one of the project's root files.
    public struct CarriedFile: Equatable, Sendable {
        public let file: ProjectRootFile
        /// The tree path it came from.
        public let source: String
        public init(file: ProjectRootFile, source: String) { self.file = file; self.source = source }
    }

    public enum KeyDropReason: Equatable, Sendable {
        case setByAppwright, buildSetting, storyboard
        /// An entry of a structured key, left out whole because this field of it couldn't come along.
        case missingRequired(String)

        public var text: String {
            switch self {
            case .setByAppwright: String(localized: "Appwright sets it", bundle: .module, comment: "Why an Info.plist key was left out of an import, after its name")
            case .buildSetting: String(localized: "it refers to an Xcode build setting", bundle: .module, comment: "Why a plist key was left out of an import, after its name")
            case .storyboard: String(localized: "storyboards aren't imported", bundle: .module, comment: "Why an Info.plist key was left out of an import, after its name")
            case .missingRequired(let field): String(localized: "it can't work without \(field)", bundle: .module, comment: "Why an Info.plist entry was left out of an import, after its name; the value is a plist key")
            }
        }
    }

    /// A key, or a value inside one, that a carried plist was written without.
    public struct DroppedKey: Equatable, Sendable {
        /// The root file it would have been in.
        public let file: ProjectRootFile
        /// The key, with the path to a nested value: `CFBundleURLTypes[0].CFBundleURLName`.
        public let key: String
        public let reason: KeyDropReason
        public init(file: ProjectRootFile, key: String, reason: KeyDropReason) { self.file = file; self.key = key; self.reason = reason }
    }

    /// Files a project can't hold, counted rather than listed.
    public enum SkipKind: String, CaseIterable, Comparable, Sendable {
        case assetCatalog, interfaceBuilder, infoPlist, entitlements, nativeCode, repoDocs, other

        public var label: String {
            switch self {
            case .assetCatalog: String(localized: "asset catalogs (.xcassets)", bundle: .module)
            case .interfaceBuilder: String(localized: "storyboards and XIBs", bundle: .module)
            case .infoPlist: String(localized: "Info.plist files", bundle: .module)
            case .entitlements: String(localized: "entitlements files", bundle: .module)
            case .nativeCode: String(localized: "Objective-C, C and C++ files", bundle: .module)
            case .repoDocs: String(localized: "repo docs (README, LICENSE…)", bundle: .module)
            case .other: String(localized: "other files", bundle: .module, comment: "Kind of file left out of an import: anything not listed elsewhere")
            }
        }

        public static func < (a: SkipKind, b: SkipKind) -> Bool {
            allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
        }
    }

    public enum Warning: Equatable, Sendable {
        case noEntryPoint
        case multipleEntryPoints([String])
        /// Files outside `Resources/` and `Assets/` that went to the top of `Assets/`.
        case assetsOutsideResources(Int)
        case invalidDomainsDropped([String])
        case invalidFlagsDropped([String])
        /// The archive's SDK version isn't a plain version number, so the default was used.
        case invalidSDKVersionReplaced(String, with: String)
        case packageNotOnGitHub(String)
        case packageWithoutVersion(String)
        case packageManifestUnreadable(String)
        case packageFailed(url: String, reason: String)
        case bundleIDReplaced
        /// A `project.json` field that couldn't be read, so its default was used.
        case manifestFieldIgnored(String)
        case iconEnlarged
        /// The archive or repo had an icon other than the project's, which a replace keeps.
        case iconNotReplaced

        public var text: String {
            switch self {
            case .noEntryPoint: String(localized: "No app entry point: no file has @main and there is no main.swift.", bundle: .module)
            case .multipleEntryPoints(let files): String(localized: "More than one entry point: \(files.joined(separator: ", ")).", bundle: .module)
            case .assetsOutsideResources(let n): String(localized: "\(n) files outside Resources/ and Assets/ went to the top of Assets/.", bundle: .module)
            case .invalidDomainsDropped(let d): String(localized: "Dropped approved domains that aren't valid: \(d.joined(separator: ", ")).", bundle: .module)
            case .invalidFlagsDropped(let f): String(localized: "Dropped custom flags that aren't valid: \(f.joined(separator: ", ")).", bundle: .module)
            case let .invalidSDKVersionReplaced(_, replacement): String(localized: "The archive's iOS SDK version couldn't be read, so the project uses iOS \(replacement).", bundle: .module)
            case .packageNotOnGitHub(let url): String(localized: "Package \(url) isn't on GitHub, so it wasn't added.", bundle: .module)
            case .packageWithoutVersion(let url): String(localized: "Package \(url) is pinned to a branch or revision, so it wasn't added.", bundle: .module)
            case .packageManifestUnreadable(let why): String(localized: "Package.swift couldn't be read (\(why)), so no packages were added from it.", bundle: .module)
            case .packageFailed(let url, let reason): String(localized: "Package \(url) couldn't be added: \(reason)", bundle: .module)
            case .bundleIDReplaced: String(localized: "The archive's bundle ID couldn't be used, so the project got a new one.", bundle: .module)
            case .manifestFieldIgnored(let field): String(localized: "project.json's “\(field)” couldn't be read, so the default was used.", bundle: .module)
            case .iconEnlarged: String(localized: "The app icon was smaller than 1024 px, so it was enlarged.", bundle: .module)
            case .iconNotReplaced: String(localized: "Replacing keeps the project's own icon, so the imported AppIcon.png wasn't used.", bundle: .module)
            }
        }
    }

    public var sourceCount = 0
    public var assetCount = 0
    public var packageCount = 0
    public var renames: [Rename] = []
    public var skips: [Skip] = []
    public var skippedByKind: [SkipKind: Int] = [:]
    public var warnings: [Warning] = []
    public var carried: [CarriedFile] = []
    public var droppedKeys: [DroppedKey] = []

    public init() {}

    public var isClean: Bool {
        renames.isEmpty && skips.isEmpty && skippedByKind.isEmpty && warnings.isEmpty && carried.isEmpty && droppedKeys.isEmpty
    }

    /// The report once a replace has kept the project's icon: it wasn't carried, and the user is told when `ignored`
    /// names it (the imported one differs from the project's).
    func replacing(ignored: [ProjectRootFile]) -> ImportReport {
        var report = self
        report.carried.removeAll { $0.file == .appIcon }
        report.warnings.removeAll { $0 == .iconEnlarged }
        if !ignored.isEmpty { report.warnings.append(.iconNotReplaced) }
        return report
    }
}
