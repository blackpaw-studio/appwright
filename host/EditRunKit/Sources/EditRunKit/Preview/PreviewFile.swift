/// The file open in the editor, with the previews its text has now.
public struct PreviewFile: Equatable, Sendable {
    /// Project-relative, as in `PreviewSession.Target`.
    public let path: String
    public let previews: [PreviewBlock]

    public init(path: String, source: String) {
        self.path = path
        previews = PreviewScanner.scan(source)
    }
}
