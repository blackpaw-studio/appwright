import SwiftUI

@main
struct PreviewsApp: App {
    init() { print("PREVIEW-E2E app entry ran") }
    var body: some Scene { WindowGroup { Text("The app, not a preview").onAppear { print("PREVIEW-E2E app appeared") } } }
}
