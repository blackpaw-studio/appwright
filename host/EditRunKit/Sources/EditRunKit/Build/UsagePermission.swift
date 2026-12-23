import Foundation

/// A permission iOS asks for with a sentence from the app's Info.plist.
public struct UsagePermission: Hashable, Identifiable, Sendable {
    /// `NS…UsageDescription`.
    public let key: String
    public var id: String { key }

    private init(_ key: String) { self.key = key }

    /// Nil for a key that isn't a usage string.
    public init?(key: String) {
        guard !ExportPlist.usageDescriptions(from: [key: "text"]).isEmpty else { return nil }
        self.init(key)
    }

    /// The ones the screen offers: what an app can ask for without an entitlement.
    public static let common: [UsagePermission] = [
        .bluetooth, .calendarsFull, .calendarsAdd, .camera, .contacts, .faceID, .localNetwork, .locationInUse, .locationAlways,
        .mediaLibrary, .microphone, .motion, .nearbyInteraction, .photosAdd, .photosFull, .reminders, .speech, .tracking,
    ]

    public static let bluetooth = UsagePermission("NSBluetoothAlwaysUsageDescription")
    public static let calendarsFull = UsagePermission("NSCalendarsFullAccessUsageDescription")
    public static let calendarsAdd = UsagePermission("NSCalendarsWriteOnlyAccessUsageDescription")
    public static let camera = UsagePermission("NSCameraUsageDescription")
    public static let contacts = UsagePermission("NSContactsUsageDescription")
    public static let faceID = UsagePermission("NSFaceIDUsageDescription")
    public static let localNetwork = UsagePermission("NSLocalNetworkUsageDescription")
    public static let locationInUse = UsagePermission("NSLocationWhenInUseUsageDescription")
    public static let locationAlways = UsagePermission("NSLocationAlwaysAndWhenInUseUsageDescription")
    public static let mediaLibrary = UsagePermission("NSAppleMusicUsageDescription")
    public static let microphone = UsagePermission("NSMicrophoneUsageDescription")
    public static let motion = UsagePermission("NSMotionUsageDescription")
    public static let nearbyInteraction = UsagePermission("NSNearbyInteractionUsageDescription")
    public static let photosAdd = UsagePermission("NSPhotoLibraryAddUsageDescription")
    public static let photosFull = UsagePermission("NSPhotoLibraryUsageDescription")
    public static let reminders = UsagePermission("NSRemindersFullAccessUsageDescription")
    public static let speech = UsagePermission("NSSpeechRecognitionUsageDescription")
    public static let tracking = UsagePermission("NSUserTrackingUsageDescription")

    /// The key itself for one that isn't in `common`.
    public var title: String {
        switch self {
        case .bluetooth: String(localized: "Bluetooth", bundle: .module, comment: "A permission an app can ask for")
        case .calendarsFull: String(localized: "Calendars", bundle: .module, comment: "A permission an app can ask for")
        case .calendarsAdd: String(localized: "Calendars (Add Only)", bundle: .module, comment: "A permission an app can ask for")
        case .camera: String(localized: "Camera", bundle: .module, comment: "A permission an app can ask for")
        case .contacts: String(localized: "Contacts", bundle: .module, comment: "A permission an app can ask for")
        case .faceID: String(localized: "Face ID", bundle: .module, comment: "A permission an app can ask for")
        case .localNetwork: String(localized: "Local Network", bundle: .module, comment: "A permission an app can ask for")
        case .locationInUse: String(localized: "Location (While Using)", bundle: .module, comment: "A permission an app can ask for")
        case .locationAlways: String(localized: "Location (Always)", bundle: .module, comment: "A permission an app can ask for")
        case .mediaLibrary: String(localized: "Media & Apple Music", bundle: .module, comment: "A permission an app can ask for")
        case .microphone: String(localized: "Microphone", bundle: .module, comment: "A permission an app can ask for")
        case .motion: String(localized: "Motion & Fitness", bundle: .module, comment: "A permission an app can ask for")
        case .nearbyInteraction: String(localized: "Nearby Interactions", bundle: .module, comment: "A permission an app can ask for")
        case .photosAdd: String(localized: "Photos (Add Only)", bundle: .module, comment: "A permission an app can ask for")
        case .photosFull: String(localized: "Photos", bundle: .module, comment: "A permission an app can ask for")
        case .reminders: String(localized: "Reminders", bundle: .module, comment: "A permission an app can ask for")
        case .speech: String(localized: "Speech Recognition", bundle: .module, comment: "A permission an app can ask for")
        case .tracking: String(localized: "Tracking", bundle: .module, comment: "A permission an app can ask for")
        default: key
        }
    }
}
