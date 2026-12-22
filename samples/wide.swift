// Slice-coverage sample for the wide framework set (issue #10): imports AppIntents and the frameworks guest apps
// most often reach for, so tracing pulls in their compile and link inputs (and the cross-import overlays such as
// _AppIntents_SwiftUI, _AppIntents_UIKit). In-app use only: no extension targets, no macros (`@Parameter` is one,
// so the intent has no parameters), no `@State` (SDK 27.2 makes it a macro). Compiled and linked, never run.
import ActivityKit
import AppIntents
import CoreBluetooth
import GameKit
import HealthKit
import PDFKit
import SQLite3
import StoreKit
import SwiftUI
import UIKit
import WidgetKit
import zlib

struct GreetIntent: AppIntent {
    static let title: LocalizedStringResource = "Greet"
    func perform() async throws -> some IntentResult { .result() }
}

enum Mood: String, AppEnum {
    case happy, calm
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Mood")
    static let caseDisplayRepresentations: [Mood: DisplayRepresentation] = [
        .happy: "Happy", .calm: "Calm",
    ]
}

struct IntentButtonScreen: View {
    var body: some View { Button(intent: GreetIntent()) { Text("Greet") } }
}

func healthIsAvailable() -> Bool { HKHealthStore.isHealthDataAvailable() }
func bluetoothManager() -> CBCentralManager { CBCentralManager() }
func localPlayer() -> GKLocalPlayer { GKLocalPlayer.local }
func emptyDocument() -> PDFDocument { PDFDocument() }
func storeProducts(_ ids: [String]) async throws -> [Product] { try await Product.products(for: ids) }
func activitiesEnabled() -> Bool { ActivityAuthorizationInfo().areActivitiesEnabled }
func reloadWidgets() { WidgetCenter.shared.reloadAllTimelines() }

// Autolinked C libraries (issue #16): the modulemaps say `link "z"` / `link "sqlite3"`, so these need their .tbd stubs.
func checksum(_ bytes: [UInt8]) -> UInt { bytes.withUnsafeBufferPointer { crc32(0, $0.baseAddress, uInt($0.count)) } }
func sqliteVersion() -> Int32 { sqlite3_libversion_number() }

@main
struct WideApp: App {
    var body: some Scene { WindowGroup { IntentButtonScreen() } }
}
