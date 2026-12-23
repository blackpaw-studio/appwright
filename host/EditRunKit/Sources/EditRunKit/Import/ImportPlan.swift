import Foundation
import AgentKit

/// What the mapper needs besides the tree.
public struct ImportContext: Sendable {
    /// The name the source suggests: a GitHub subdir's last component, else the repo. Nil for a zip.
    public var name: String?
    /// Used when `name` is nil and the tree has no single top folder: the zip's file name without its extension.
    public var fallbackName: String
    public var origin: ProjectOrigin?
    public var limits: ImportMapper.Limits
    /// The SDK a project without a usable one gets: the global default.
    public var defaultSDKVersion: String
    /// Entries of the archive that weren't unpacked because of their names (`ProjectZipExtractor.extract`), for the report.
    public var unusablePaths: [String] = []
    /// Turns a repo's icon image into what `AppIcon.png` stores. The image is a stranger's, so it gets the lower limit.
    public var normalizeIcon: @Sendable (Data) throws -> Data = { try AppIconImage.normalize($0, limit: .stored).png }

    public init(name: String? = nil, fallbackName: String, origin: ProjectOrigin? = nil, limits: ImportMapper.Limits = .standard,
                defaultSDKVersion: String = BuildSettings.legacySDKVersion) {
        self.defaultSDKVersion = defaultSDKVersion
        self.name = name
        self.fallbackName = fallbackName
        self.origin = origin
        self.limits = limits
    }
}

/// A package the importer resolves at commit time. `version` is `PackageManager.add`'s tool syntax.
public struct PackageRequest: Equatable, Sendable {
    public let url: String
    public let version: String
    public init(url: String, version: String) { self.url = url; self.version = version }
}

/// The project an import will create: its metadata, and which tree paths become which project files.
public struct ImportPlan: Equatable, Sendable {
    public enum Shape: Equatable, Sendable { case shareSource, bestEffort }

    /// A project file (`name`, a source name or an `Assets/`-relative path) and the tree path it comes from.
    public struct File: Equatable, Sendable {
        public let name: String
        public let path: String
        public init(name: String, path: String) { self.name = name; self.path = path }
    }

    public var shape: Shape
    public var name: String
    public var displayName: String
    /// The manifest's bundle ID, unvalidated; nil for a best-effort import. The commit decides whether to keep it.
    public var bundleID: String?
    /// Nil means the icon derived from the name.
    public var icon: AppIcon?
    public var template: ProjectTemplate?
    public var build: BuildSettings
    public var allowedDomains: [String]
    public var origin: ProjectOrigin?
    public var sources: [File]
    public var assets: [File]
    public var assetOrder: [String]
    /// Tree path of an Appwright `Packages.resolved`, copied as is.
    public var packagesResolved: String?
    /// Tree path of the agent notes, copied as is.
    public var notes: String?
    /// Packages to resolve at commit (best-effort imports only).
    public var packages: [PackageRequest]
    /// Test files: `name` is `Tests/<name>.swift`. They never enter `sources` or the file order.
    public var tests: [File] = []
    /// The project's root files as they will be written: a Share Source archive's own bytes, or what a best-effort
    /// import made of a repo's.
    public var rootFiles: [ProjectRootFile: Data] = [:]
}

public struct ImportMapping: Equatable, Sendable {
    public let plan: ImportPlan
    public let report: ImportReport
}

public enum ImportError: Error, Equatable, LocalizedError {
    case noSwiftSources
    case unreadable(String)
    case symlink(String)
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noSwiftSources: String(localized: "No Swift sources found.", bundle: .module)
        case .unreadable(let path): String(localized: "“\(path)” couldn't be read.", bundle: .module)
        case .symlink(let path): String(localized: "The import contains a symbolic link: “\(path)”.", bundle: .module)
        case .writeFailed(let reason): String(localized: "The project couldn't be written: \(reason)", bundle: .module)
        }
    }
}
