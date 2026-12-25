import Foundation
import SwiftUI

enum CacheCleaner {

    @discardableResult
    static func clear() -> Int64 {
        let fileManager = FileManager.default

        let directories: [URL] = [
            fileManager.urls(
                for: .cachesDirectory,
                in: .userDomainMask
            ).first!,
            fileManager.temporaryDirectory
        ]

        var freedBytes: Int64 = 0

        for directory in directories {
            guard let contents = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey],
                options: []
            ) else {
                continue
            }

            for item in contents {
                if let size = directorySize(item) {
                    freedBytes += size
                }

                try? fileManager.removeItem(at: item)
            }
        }

        return freedBytes
    }

    private static func directorySize(_ url: URL) -> Int64? {
        let fileManager = FileManager.default

        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey],
            options: []
        ) else {
            return (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
                .map(Int64.init)
        }

        var total: Int64 = 0

        for case let fileURL as URL in enumerator {
            let size = try? fileURL.resourceValues(
                forKeys: [.fileSizeKey]
            ).fileSize

            total += Int64(size ?? 0)
        }

        return total
    }
}

struct CacheCleanerButton: View {

    @State private var showConfirmation = false
    @State private var showResult = false
    @State private var resultMessage = ""

    var body: some View {
        Button {
            showConfirmation = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "trash")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Clear Cache")
                        .foregroundStyle(.primary)

                    Text("Remove temporary files and cached data")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .confirmationDialog(
            "Clear Cached Data?",
            isPresented: $showConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear Cache", role: .destructive) {
                let freedBytes = CacheCleaner.clear()

                let formatter = ByteCountFormatter()
                formatter.countStyle = .file

                let formattedSize = formatter.string(
                    fromByteCount: freedBytes
                )

                resultMessage = "\(formattedSize) of cache data cleared."
                showResult = true
            }

            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will remove all contents in Library/Caches and the temporary directory. Your projects and app data will not be affected.")
        }
        .alert(
            "Cache Cleared",
            isPresented: $showResult
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(resultMessage)
        }
    }
}
