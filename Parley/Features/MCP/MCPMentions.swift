import Foundation
import ParleyDomain

/// What a tool says went wrong, in words its caller can act on.
struct MCPError: LocalizedError, Equatable {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum MCPMentions {
    /// A mention over each person's "@name" in `text`, in UTF-16 units as Google Chat counts them. Each is searched
    /// after the one before, so a name can repeat; a name the text lacks is an error, so nothing is sent half-mentioned.
    static func ranges(in text: String, _ mentions: [(id: String, name: String)]) throws -> [TextStyleRange] {
        let body = text as NSString
        var from = 0
        return try mentions.map { mention in
            guard !mention.id.isEmpty, !mention.name.isEmpty else {
                throw MCPError("Each mention needs an `id` and a `name`.")
            }
            let found = body.range(
                of: "@" + mention.name, range: NSRange(location: from, length: body.length - from))
            guard found.location != NSNotFound else {
                throw MCPError(
                    "The text has no \"@\(mention.name)\" for that mention. Write each one in the text, in the order of `mentions`. Nothing was sent."
                )
            }
            from = found.location + found.length
            return TextStyleRange(
                style: .mention(userID: PersonID(mention.id)), start: found.location, length: found.length)
        }
    }
    /// The `mentions` argument: a list of `{id, name}`.
    static func ranges(in text: String, argument: JSONValue?) throws -> [TextStyleRange] {
        try ranges(
            in: text,
            (argument?.array ?? []).map { (id: $0["id"]?.string ?? "", name: $0["name"]?.string ?? "") })
    }
}
