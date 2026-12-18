import Foundation

/// How an attachment's bytes go back to an MCP client.
enum MCPFiles {
    /// A picture larger than this is refused instead of filling the client's context.
    static let largestInline = 4_000_000
    static let largestText = 200_000

    /// The picture format the bytes start with, as a MIME type: a preview's format is the server's choice, whatever
    /// the attachment's own type says.
    static func imageType(_ data: Data) -> String? {
        let head = [UInt8](data.prefix(12))
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if head.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        if head.starts(with: [0x47, 0x49, 0x46, 0x38]) { return "image/gif" }
        if head.count == 12, head.starts(with: [0x52, 0x49, 0x46, 0x46]), Array(head[8...]) == [0x57, 0x45, 0x42, 0x50]
        {
            return "image/webp"
        }
        return nil
    }
    static func isText(_ contentType: String) -> Bool {
        contentType.hasPrefix("text/") || ["application/json", "application/xml"].contains(contentType)
    }
    /// Writes a downloaded file into a new temporary folder. Its name came from someone else's message, so only its last
    /// path component is used.
    static func save(_ data: Data, named name: String) throws -> URL {
        let last = (name as NSString).lastPathComponent
        let safe = ["", ".", "..", "/"].contains(last) ? "attachment" : last
        let folder = FileManager.default.temporaryDirectory.appending(path: "Parley MCP").appending(
            path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: safe)
        try data.write(to: file)
        return file
    }
}
