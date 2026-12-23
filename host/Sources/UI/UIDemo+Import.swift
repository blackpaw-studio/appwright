import AgentKit
import EditRunKit
import Foundation
import UIKit

extension UIDemo {
    /// The import scenes' scripted fetches. `import-collision` serves a Share Source export of Weather Card itself (same
    /// bundle ID); `import-report` a SwiftPM-and-Xcode repo with things to skip, rename and warn about.
    @MainActor
    static func importDemo(_ scene: Scene, store: ProjectStore) -> ImportDemo? {
        switch scene {
        case .importMenu: return ImportDemo(start: .menu)
        case .importGitHub: return ImportDemo(start: .gitHubSheet)
        case .importGitHubError:
            return ImportDemo(start: .gitHubSheetSubmitted("octo/weather-private"), gitHubText: "octo/weather-private") { _, _ in
                throw GitHubImportError.notFound(repo: "octo/weather-private", hasToken: false)
            }
        case .importCollision, .importRefused:
            guard let weather = store.list().projects.first(where: { $0.name == "Weather Card" }) else { return nil }
            let manifest = (try? JSONEncoder().encode(SharedProjectManifest(project: weather))) ?? Data()
            let refused = scene == .importRefused
            return ImportDemo(start: refused ? .gitHubThenReplace("octo/weather-card") : .gitHub("octo/weather-card"),
                              isAgentBusy: refused, fetchGitHub: ImportDemo.repo([
                "Weather Card/project.json": manifest,
                "Weather Card/ContentView.swift": Data(weatherCard.utf8),
                "Weather Card/App.swift": Data("import SwiftUI\n\n@main struct WeatherApp: App {\n    var body: some Scene { WindowGroup { ContentView() } }\n}\n".utf8),
            ]))
        case .importReport:
            let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(count: 64)
            return ImportDemo(start: .gitHub("octo/weather"), fetchGitHub: ImportDemo.repo([
                "Sources/Weather/WeatherApp.swift": Data("import SwiftUI\n\n@main struct WeatherApp: App {\n    var body: some Scene { WindowGroup { Text(\"Hi\") } }\n}\n".utf8),
                "Sources/Weather/Views/Forecast.swift": Data("struct ForecastView {}\n".utf8),
                "Sources/Weather/Models/Forecast.swift": Data("struct Forecast {}\n".utf8),
                "Sources/Weather/Resources/cities.json": Data("[]".utf8),
                "Weather/Base.lproj/Main.storyboard": Data("<document/>".utf8),
                "Weather/Info.plist": plist("""
                <key>CFBundleIdentifier</key><string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
                <key>CFBundleName</key><string>$(PRODUCT_NAME)</string>
                <key>NSLocationWhenInUseUsageDescription</key><string>Shows the forecast where you are.</string>
                <key>UIMainStoryboardFile</key><string>Main</string>
                """),
                "Weather/Weather.entitlements": plist("""
                <key>com.apple.developer.game-center</key><true/>
                <key>keychain-access-groups</key><array><string>$(AppIdentifierPrefix)weather</string></array>
                """),
                "Weather/Assets.xcassets/AppIcon.appiconset/Contents.json": Data("{}".utf8),
                "Weather/Assets.xcassets/AppIcon.appiconset/Icon-1024.png": demoIcon,
                "docs/screenshot.png": png,
                "README.md": Data("# Weather\n".utf8),
                "LICENSE": Data("MIT\n".utf8),
            ]))
        default: return nil
        }
    }

    private static func plist(_ body: String) -> Data {
        Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<plist version=\"1.0\"><dict>\(body)</dict></plist>\n".utf8)
    }

    /// A real PNG: the import reads an icon's size before taking it.
    @MainActor private static var demoIcon: Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 1024, height: 1024), format: format).pngData { context in
            UIColor.systemBlue.setFill()
            context.fill(context.format.bounds)
        }
    }
}
