import AgentKitUI
import EditRunKit
import SwiftUI

extension AttachmentFileImporter {
    /// The composer's Files item through `copyingFileImporter`, so the picker works on sideloaded installs that
    /// SwiftUI's `.fileImporter` can't select a file on. The picker's copies are deleted once they are staged.
    static let copying = AttachmentFileImporter(present: { content, isPresented, onPicked in
        AnyView(content.copyingFileImporter(isPresented: isPresented, allowedContentTypes: [.data],
                                            allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { onPicked(urls) }
        })
    }, didStage: { PickedCopy.discard($0) })
}
