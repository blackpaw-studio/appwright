import Foundation

/// What the person sees when getting the SDK fails: a short sentence-case title, one plain
/// sentence or two, and the action that helps. No implementation terms reach them.
public struct SDKProblem: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case signIn
        case openAgreement(URL)
        case retry
        case chooseFile
        case none
    }

    public let title: String
    public let message: String
    public let action: Action

    public static func download(_ error: SDKDownloadError) -> SDKProblem {
        switch error {
        case .sessionExpired:
            SDKProblem(title: String(localized: "Sign in again", bundle: .module), message: String(localized: "Your Apple sign-in has expired. Sign in again to continue the download.", bundle: .module), action: .signIn)
        case .agreementRequired(let url):
            SDKProblem(title: String(localized: "Accept Apple's agreement", bundle: .module),
                       message: String(localized: "Apple needs you to accept the latest Apple Developer agreement before you can download. Accept it, then try again.", bundle: .module),
                       action: .openAgreement(url))
        case .offline:
            SDKProblem(title: String(localized: "You're offline", bundle: .module), message: String(localized: "Connect to the internet and try again. The download continues from where it stopped.", bundle: .module),
                       action: .retry)
        case let .insufficientStorage(needed, available):
            SDKProblem(title: String(localized: "Not enough storage", bundle: .module),
                       message: String(localized: "The download needs \(megabytes(needed)) free, and this iPhone has \(megabytes(available)). Free up some space and try again.", bundle: .module),
                       action: .retry)
        case .checksumMismatch, .corruptDownload:
            SDKProblem(title: String(localized: "The download was damaged", bundle: .module), message: String(localized: "Some files didn't arrive intact. Try again to download them.", bundle: .module), action: .retry)
        case .rangeUnsupported:
            SDKProblem(title: String(localized: "Apple's server can't send the SDK", bundle: .module),
                       message: String(localized: "Apple's server offered all of Xcode instead of just the iOS SDK. Try again later.", bundle: .module), action: .retry)
        case .server:
            SDKProblem(title: String(localized: "Apple's server isn't responding", bundle: .module), message: String(localized: "Try again in a few minutes.", bundle: .module), action: .retry)
        case .unexpectedResponse:
            SDKProblem(title: String(localized: "The download didn't start", bundle: .module), message: String(localized: "Apple's server answered in a way Appwright didn't expect. Try again.", bundle: .module),
                       action: .retry)
        case .indexUnavailable:
            SDKProblem(title: String(localized: "Can't prepare the download", bundle: .module), message: String(localized: "Appwright couldn't read its list of SDK files. Update Appwright, then try again.", bundle: .module),
                       action: .none)
        case .updateRequired:
            SDKProblem(title: String(localized: "Update Appwright", bundle: .module), message: String(localized: "This iOS SDK needs a newer version of Appwright.", bundle: .module), action: .none)
        case .writeFailed:
            SDKProblem(title: String(localized: "Couldn't save the SDK", bundle: .module), message: String(localized: "Free up some storage, then try again.", bundle: .module), action: .retry)
        case .cancelled:
            SDKProblem(title: String(localized: "Download cancelled", bundle: .module), message: String(localized: "Get the iOS SDK whenever you're ready to build.", bundle: .module), action: .none)
        }
    }

    public static func importing(_ error: SDKImportError, version: String) -> SDKProblem {
        switch error {
        case .notASliceZip:
            SDKProblem(title: String(localized: "Can't read this file", bundle: .module), message: String(localized: "Choose the SDK zip you made on your Mac.", bundle: .module), action: .chooseFile)
        case .missingFile(let path):
            SDKProblem(title: String(localized: "Files are missing", bundle: .module),
                       message: String(localized: "The zip doesn't include \(name(path)). Make it again on your Mac, then choose the new zip.", bundle: .module), action: .chooseFile)
        case .checksumMismatch(let path):
            SDKProblem(title: String(localized: "Wrong Xcode version", bundle: .module),
                       message: String(localized: "\(name(path)) doesn't match iOS \(version). Make the zip from Xcode \(version), then choose it again.", bundle: .module), action: .chooseFile)
        case let .insufficientStorage(needed, available):
            SDKProblem(title: String(localized: "Not enough storage", bundle: .module),
                       message: String(localized: "Importing needs \(megabytes(needed)) free, and this iPhone has \(megabytes(available)). Free up some space and try again.", bundle: .module),
                       action: .chooseFile)
        case let .unsupportedVersion(declared):
            SDKProblem(title: String(localized: "Can't use this SDK", bundle: .module), message: String(localized: "This version of Appwright can't use the iOS \(declared) SDK.", bundle: .module), action: .chooseFile)
        case .indexUnavailable:
            SDKProblem(title: String(localized: "Can't prepare the import", bundle: .module), message: String(localized: "Appwright couldn't read its list of SDK files. Update Appwright, then try again.", bundle: .module),
                       action: .none)
        case .writeFailed:
            SDKProblem(title: String(localized: "Couldn't save the SDK", bundle: .module), message: String(localized: "Free up some storage, then try again.", bundle: .module), action: .chooseFile)
        }
    }

    static func megabytes(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .decimal)
    }

    private static func name(_ path: String) -> String { (path as NSString).lastPathComponent }
}
