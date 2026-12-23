import Foundation

public enum ProjectZipError: Error, Equatable, LocalizedError {
    case notAZip
    case archiveTooLarge
    case tooManyEntries
    /// The running total of inflated bytes passed the cap while writing this entry.
    case extractedTooLarge(String)
    /// Absolute, `..`, `.`, empty, backslash or NUL path components.
    case unsafePath(String)
    case symlink(String)
    case encrypted(String)
    /// Two entries share a path (ignoring case), or a file and a folder do.
    case duplicateEntry(String)
    case unsupported(String)
    case corrupt(String)
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notAZip: String(localized: "The file isn't a zip archive.", bundle: .module)
        case .archiveTooLarge: String(localized: "The zip is too large to import (25 MB at most).", bundle: .module)
        case .tooManyEntries: String(localized: "The zip has too many files to import (10,000 at most).", bundle: .module)
        case .extractedTooLarge(let n): String(localized: "The zip expands to more than 150 MB (stopped at “\(n)”).", bundle: .module)
        case .unsafePath(let n): String(localized: "The zip contains an unsafe path: “\(n)”.", bundle: .module)
        case .symlink(let n): String(localized: "The zip contains a symbolic link: “\(n)”.", bundle: .module)
        case .encrypted(let n): String(localized: "The zip contains an encrypted file: “\(n)”.", bundle: .module)
        case .duplicateEntry(let n): String(localized: "The zip contains “\(n)” more than once.", bundle: .module)
        case .unsupported(let what): String(localized: "The zip uses a feature Appwright can't read (\(what)).", bundle: .module)
        case .corrupt(let n): String(localized: "The zip is damaged at “\(n)”.", bundle: .module)
        case .writeFailed(let reason): String(localized: "The zip couldn't be unpacked: \(reason)", bundle: .module)
        }
    }
}

/// Unpacks a project zip into a fresh directory, all or nothing. Every entry name is checked before anything is
/// written, and Finder's metadata (`__MACOSX/`, `._*`, `.DS_Store`) is dropped. An entry whose name breaks the rule in
/// `UntrustedText` is left out, before its name is looked at any further.
public enum ProjectZipExtractor {
    /// Deepest path accepted; checked before any per-path work.
    public static let maxPathComponents = 64

    /// Extracts to a hidden temp folder beside `destination`, then renames it into place. `destination` must not
    /// exist. A failure removes the temp folder and leaves nothing at `destination`. Returns the files left out for their names,
    /// cut for the report.
    @discardableResult
    public static func extract(zip: URL, to destination: URL, limits: ImportLimits = .standard) throws(ProjectZipError) -> [String] {
        let fm = FileManager.default
        guard let size = (try? fm.attributesOfItem(atPath: zip.path))?[.size] as? NSNumber else { throw .notAZip }
        guard size.intValue <= limits.maxCompressedBytes else { throw .archiveTooLarge }
        let reader: ZipReader
        do {
            reader = try ZipReader(url: zip, limits: .init(maxEntries: limits.maxEntries, maxDirectoryBytes: limits.maxCompressedBytes))
        } catch {
            throw map(error, entry: zip.lastPathComponent)
        }
        let planned = try plan(reader.entries.filter { UntrustedText.isUsablePath($0.name) })
        guard !fm.fileExists(atPath: destination.path) else { throw .writeFailed(String(localized: "the destination already exists", bundle: .module)) }
        let temp = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).tmp-\(UUID().uuidString)")
        do {
            try fm.createDirectory(at: temp, withIntermediateDirectories: true)
            try write(planned, from: reader, into: temp, limits: limits)
            try fm.moveItem(at: temp, to: destination)
        } catch {
            try? fm.removeItem(at: temp)
            throw map(error, entry: zip.lastPathComponent)
        }
        return reader.entries.map(\.name).filter(isLostFile).map(UntrustedText.forReport)
    }

    /// Whether `name` is a file that a person would miss: not a folder, nor Finder's copy of one. Read as bytes, for what it is.
    private static func isLostFile(_ name: String) -> Bool {
        !UntrustedText.isUsablePath(name) && name.utf8.last != UInt8(ascii: "/") && !name.utf8.starts(with: "__MACOSX/".utf8)
    }

    private struct Planned {
        let entry: ZipReader.Entry
        let components: [String]
    }

    /// Validates every entry and returns the ones to write, in archive order.
    private static func plan(_ entries: [ZipReader.Entry]) throws(ProjectZipError) -> [Planned] {
        var paths = ClaimedPaths()
        var planned: [Planned] = []
        for entry in entries {
            let components = try components(of: entry.name)
            if isMetadata(components) { continue }
            if entry.isSymlink { throw .symlink(entry.name) }
            guard paths.claim(components, isDirectory: entry.isDirectory) else { throw .duplicateEntry(entry.name) }
            planned.append(Planned(entry: entry, components: components))
        }
        return planned
    }

    /// The path's components; refuses anything that could resolve outside the destination.
    private static func components(of name: String) throws(ProjectZipError) -> [String] {
        let trimmed = name.hasSuffix("/") ? String(name.dropLast()) : name
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !trimmed.isEmpty, !name.contains("\0"), !name.contains("\\"),
              parts.count <= maxPathComponents,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw .unsafePath(name) }
        return parts
    }

    private static func isMetadata(_ components: [String]) -> Bool {
        guard let last = components.last else { return false }
        return components[0] == "__MACOSX" || last == ".DS_Store" || last.hasPrefix("._")
    }

    private static func write(_ planned: [Planned], from reader: ZipReader, into root: URL, limits: ImportLimits) throws {
        let fm = FileManager.default
        var total = 0
        for item in planned {
            let url = item.components.reduce(root) { $0.appendingPathComponent($1) }
            if item.entry.isDirectory {
                try fm.createDirectory(at: url, withIntermediateDirectories: true)
                continue
            }
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // O_EXCL: a name the checks above missed must never overwrite a file already written.
            let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
            guard descriptor >= 0 else {
                throw errno == EEXIST ? ProjectZipError.duplicateEntry(item.entry.name) : ProjectZipError.writeFailed(item.entry.name)
            }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? handle.close() }
            var overCap = false
            do {
                try reader.read(item.entry) { bytes in
                    total += bytes.count
                    guard total <= limits.maxExtractedBytes else { overCap = true; throw ProjectZipError.extractedTooLarge(item.entry.name) }
                    try handle.write(contentsOf: Data(bytes))
                }
            } catch {
                if overCap { throw ProjectZipError.extractedTooLarge(item.entry.name) }
                throw map(error, entry: item.entry.name)
            }
        }
    }

    private static func map(_ error: Error, entry: String) -> ProjectZipError {
        switch error {
        case let error as ProjectZipError: return error
        case let failure as ZipReader.Failure:
            switch failure {
            case .notAZip: return .notAZip
            case .tooLarge: return .tooManyEntries
            case .encrypted(let name): return .encrypted(name)
            case .unsupported(let what): return .unsupported(what)
            case .corrupt(let name): return .corrupt(name)
            }
        case is CocoaError: return .writeFailed(error.localizedDescription)
        default: return .corrupt(entry)
        }
    }
}

/// The files and folders of an archive as a tree, names compared as APFS does (`ImportNames.collisionKey`). Each part of a path
/// is folded and looked up once, on its own: with whole paths, a deep one is read again for every folder it is in.
struct ClaimedPaths {
    private struct Name: Hashable {
        let parent: Int
        let key: String
    }

    private static let root = 0
    private var nodes: [Name: Int] = [:]
    private var files = Set<Int>()

    /// False when a file already has this path or one of its parents, or when a file would take a folder's.
    mutating func claim(_ components: [String], isDirectory: Bool) -> Bool {
        var node = Self.root
        for (index, component) in components.enumerated() {
            let name = Name(parent: node, key: ImportNames.collisionKey(component))
            let known = nodes[name]
            if let known, files.contains(known) { return false }
            let isFile = !isDirectory && index == components.count - 1
            if isFile, known != nil { return false }
            node = known ?? nodes.count + 1
            nodes[name] = node
            if isFile { files.insert(node) }
        }
        return true
    }
}
