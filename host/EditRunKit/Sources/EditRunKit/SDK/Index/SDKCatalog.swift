import Foundation

/// The SDK each toolchain build expects, and the sha256 of its index.
public enum SDKCatalog {
    public struct Pin: Equatable, Sendable {
        public let sdkName: String
        public let sdkVersion: String
        public let indexSHA256: String
        /// Bundled resource name (without ".json").
        public let resourceName: String

        public init(sdkName: String, sdkVersion: String, indexSHA256: String, resourceName: String) {
            self.sdkName = sdkName; self.sdkVersion = sdkVersion; self.indexSHA256 = indexSHA256; self.resourceName = resourceName
        }
    }

    /// The device SDK this toolchain links against. Rebuild the index with
    /// scripts/sdk-index/build_sdk_index.py and update the hash when the toolchain moves.
    public static let iphoneos = Pin(sdkName: "iphoneos", sdkVersion: "27.2",
                                     indexSHA256: "340309026235772f644e24ea68c282059c2bbbbcc23e7fe6713134b20eed7bd6",
                                     resourceName: "iphoneos-27.2")

    public static func pin(for sdkName: String) -> Pin? { sdkName == iphoneos.sdkName ? iphoneos : nil }

    /// Where a published copy of the index lives. Nil until public hosting is decided; the
    /// bundled copy is enough to ship.
    public static let remoteIndexURL: URL? = nil
}
