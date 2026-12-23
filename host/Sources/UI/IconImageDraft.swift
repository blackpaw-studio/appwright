import CoreGraphics
import EditRunKit
import Foundation
import Observation
import PhotosUI
import SwiftUI

/// What saving the Edit Icon sheet does to the project's `AppIcon.png`.
enum IconImageChange: Equatable {
    case keep
    case replace(Data)
    case remove
}

/// The image half of the Edit Icon sheet: a picture is read and turned into an icon off the main thread, and nothing
/// reaches the project until the sheet is saved.
@MainActor @Observable
final class IconImageDraft {
    struct Picked: Equatable, Sendable {
        let png: Data
        /// The finished icon, at display size.
        let icon: CGImage
        /// The whole picture, when only its centre is used.
        let original: CGImage?
        /// The side of the square that had to be scaled up.
        let upscaledFrom: Int?
    }

    private(set) var change: IconImageChange = .keep
    private(set) var picked: Picked?
    /// A choice is being read; a photo can come from iCloud, so this may take a while.
    private(set) var isLoading = false
    var errorMessage: String?
    /// Only the latest choice counts: a slow one that finishes late is dropped.
    @ObservationIgnored private var generation = 0

    private struct NoData: Error {}
    private nonisolated static let originalPixels = 480

    func choose(photo: PhotosPickerItem) async {
        await choose {
            guard let data = try await photo.loadTransferable(type: Data.self) else { throw NoData() }
            return data
        }
    }

    func choose(file: URL) async {
        await choose {
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= AppIconImage.maxSourceBytes else { throw AppIconImageError.tooLarge }
            return try Data(contentsOf: file)
        }
    }

    /// Returns once the picture is ready, refused or superseded.
    func choose(_ load: @escaping @Sendable () async throws -> Data) async {
        generation += 1
        let current = generation
        isLoading = true
        let result = await Task.detached { () -> Result<Picked, any Error> in
            do { return .success(try Self.prepare(await load())) } catch { return .failure(error) }
        }.value
        guard generation == current else { return }
        isLoading = false
        switch result {
        case .success(let picked):
            self.picked = picked
            change = .replace(picked.png)
        case .failure(let error):
            errorMessage = (error as? AppIconImageError)?.description(for: .user)
                ?? String(localized: "It couldn't be loaded. If it's stored in iCloud, check your connection and try again.")
        }
    }

    func remove() {
        generation += 1
        isLoading = false
        picked = nil
        change = .remove
    }

    private nonisolated static func prepare(_ data: Data) throws -> Picked {
        let normalized = try AppIconImage.normalize(data)
        let upscaledFrom = normalized.warnings.lazy.compactMap { warning -> Int? in
            guard case .upscaled(let side) = warning else { return nil }
            return side
        }.first
        return Picked(png: normalized.png,
                      icon: try AppIconImage.scaled(AppIconImage.icon(normalized.png), pixels: ProjectIconLoader.displayPixels),
                      original: normalized.warnings.contains(.cropped) ? try AppIconImage.thumbnail(data, maxPixels: originalPixels) : nil,
                      upscaledFrom: upscaledFrom)
    }
}
