import AgentKit
import CoreGraphics
import Foundation

/// What a project folder's `AppIcon.png` amounts to. Loading decodes the image, once, so do it off the main thread.
public enum ProjectAppIcon {
    /// No file: the project uses its symbol and tint.
    case none
    /// The decoded icon, at most `AppIconImage.side` pixels wide.
    case image(CGImage)
    /// There is a file, but it can't be an icon. The project uses its symbol and tint, and the build log says why.
    case unusable(any Error)

    public static func load(in directory: URL) -> ProjectAppIcon {
        do {
            guard let data = try ProjectRootFile.appIcon.read(in: directory) else { return .none }
            return .image(try AppIconImage.icon(data))
        } catch {
            return .unusable(error)
        }
    }

    public var image: CGImage? {
        guard case .image(let image) = self else { return nil }
        return image
    }

    /// One line for the build log, which stays English.
    public var buildWarning: String? {
        guard case .unusable(let error) = self else { return nil }
        return "warning: \(ProjectRootFile.appIcon.rawValue) isn't used, so the app keeps its symbol icon: \(error.message(for: .model))"
    }

    /// The image for the screen; nil when the symbol should be drawn.
    public func scaled(pixels: Int) -> CGImage? {
        image.flatMap { try? AppIconImage.scaled($0, pixels: pixels) }
    }
}
