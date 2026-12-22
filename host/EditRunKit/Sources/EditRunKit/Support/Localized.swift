import Foundation

extension LocalizedStringResource.BundleDescription {
    /// This package's catalog, spelled like `String(localized:bundle: .module)`.
    static var module: Self { .atURL(Bundle.module.bundleURL) }
}
