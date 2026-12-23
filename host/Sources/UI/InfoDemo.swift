import AgentKit
import EditRunKit
import Foundation

/// The plists behind the Info screenshot scenes, written into the demo project as a person would.
enum InfoDemo {
    static func seed(_ scene: UIDemo.Scene, store: ProjectStore, projectID: UUID) {
        switch scene {
        case .infoEntitlements, .infoEntitlementsLocked, .projectSettings:
            write(infoPlist, to: .infoPlist, store, projectID)
            write(entitlements, to: .entitlements, store, projectID)
        case .infoEntitlementsError, .projectSettingsError, .infoPlistIssue:
            // The closing tag of the last string is misspelled, on line 10.
            write(infoPlist.replacingOccurrences(of: "2.1</string>", with: "2.1</strin>"), to: .infoPlist, store, projectID)
            write(entitlements.replacingOccurrences(of: "</array>", with: ""), to: .entitlements, store, projectID)
        default: break
        }
    }

    private static func write(_ text: String, to file: ProjectRootFile, _ store: ProjectStore, _ projectID: UUID) {
        try? store.writeRootFile(file, Data(text.utf8), in: projectID)
    }

    private static func plist(_ keys: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        \(keys)
        </dict>
        </plist>

        """
    }

    private static let infoPlist = plist("""
            <key>NSLocationWhenInUseUsageDescription</key>
            <string>Show the forecast for where you are.</string>
            <key>NSCalendarsWriteOnlyAccessUsageDescription</key>
            <string>Add a reminder to your calendar when rain is on the way, so you remember an umbrella.</string>
            <key>CFBundleDisplayName</key><string>Weather</string>
            <key>CFBundleShortVersionString</key><string>2.1</string>
            <key>UISupportedInterfaceOrientations</key>
            <array>
                <string>UIInterfaceOrientationPortrait</string>
            </array>
        """)

    private static let entitlements = plist("""
            <key>com.apple.security.application-groups</key>
            <array>
                <string>group.com.example.weathercard.shared</string>
            </array>
            <key>com.apple.developer.game-center</key>
            <true/>
        """)
}
