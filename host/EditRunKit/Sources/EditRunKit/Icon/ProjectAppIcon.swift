import AgentKit
import CoreGraphics
import Foundation

/// What a project folder's `AppIcon.png` amounts to. Reading it decodes the image, so load it off the main thread.
public enum ProjectAppIcon {
    /// No file: the project uses its symbol and tint.
    case none
    /// A square PNG or JPEG that decodes.
    case image(Data)
    /// There is a file, but it can't be an icon. The project uses its symbol and tint, and the build log says why.
    case unusable(any Error)

    public static func load(in directory: URL) -> ProjectAppIcon {
        do {
            guard let data = try ProjectRootFile.appIcon.read(in: directory) else { return .none }
            try AppIconImage.validate(data)
            return .image(data)
        } catch {
            return .unusable(error)
        }
    }

    public var usableData: Data? {
        guard case .image(let data) = self else { return nil }
        return data
    }

    /// One line for the build log, which stays English.
    public var buildWarning: String? {
        guard case .unusable(let error) = self else { return nil }
        return "warning: \(ProjectRootFile.appIcon.rawValue) isn't used, so the app keeps its symbol icon: \(error.message(for: .model))"
    }

    /// The image for the screen; nil when the symbol should be drawn.
    public func thumbnail(maxPixels: Int) -> CGImage? {
        usableData.flatMap { try? AppIconImage.iconThumbnail($0, maxPixels: maxPixels) }
    }
}
