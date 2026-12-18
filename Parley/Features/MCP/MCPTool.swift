import Foundation

/// One tool the server offers: what a client reads about it, and what runs when the client calls it.
struct MCPTool: Sendable {
    struct Parameter: Sendable {
        enum Kind: Sendable { case string, boolean, integer, strings, mentions }
        var name: String
        var kind: Kind
        var description: String
        var required = false

        static func string(_ name: String, _ description: String, required: Bool = false) -> Parameter {
            Parameter(name: name, kind: .string, description: description, required: required)
        }
        static func boolean(_ name: String, _ description: String) -> Parameter {
            Parameter(name: name, kind: .boolean, description: description)
        }
        static func strings(_ name: String, _ description: String, required: Bool = false) -> Parameter {
            Parameter(name: name, kind: .strings, description: description, required: required)
        }
        static let conversation = string(
            "conversation_id", "A conversation id from list_conversations, or a Google Chat link to it.", required: true
        )
        static let markdown = string(
            "text",
            "The message, in Markdown: **bold**, *italic*, ~~strike~~, `code`, fenced code blocks, - and 1. lists, "
                + "> quotes and [label](https://…) links.", required: true)
        static let plain = boolean("plain", "Send the text as typed, with no Markdown read from it.")
        static let message = string("message_id", "The message's `id`.", required: true)
        static let thread = string("thread_id", "The message's `thread_id`, when it has one.")
        static let limit = Parameter(
            name: "limit", kind: .integer,
            description: "The most messages to return. Without it, a whole page of about 30.")
        static let cursor = string("cursor", "The previous answer's `cursor`, for what follows it.")
        static let mentions = Parameter(
            name: "mentions", kind: .mentions,
            description: "The people to mention, in the order their @names appear in the text. Each one's "
                + "\"@\" + `name` must be in the text. For everyone in a space: id \"@all\", name \"all\".")

        var schema: JSONValue {
            var json: [String: JSONValue] = ["description": .string(description)]
            switch kind {
            case .string: json["type"] = "string"
            case .boolean: json["type"] = "boolean"
            case .integer: json["type"] = "integer"
            case .strings:
                json["type"] = "array"
                json["items"] = ["type": "string"]
            case .mentions:
                json["type"] = "array"
                json["items"] = [
                    "type": "object", "required": ["id", "name"],
                    "properties": [
                        "id": [
                            "type": "string", "description": "The person's id, from list_members or search_people.",
                        ],
                        "name": ["type": "string", "description": "The name written after the @ in the text."],
                    ],
                ]
            }
            return .object(json)
        }
    }

    var name: String
    var description: String
    var parameters: [Parameter] = []
    /// It sends or changes something: offered only when Settings allows changes, and a client asks before calling it.
    var writes = false
    /// What it changes can't be brought back.
    var destructive = false
    /// It needs the Google Chat session; the one that opens the app to sign in does not.
    var needsSession = true
    var run: @Sendable (MCPServer, JSONValue) async throws -> [JSONValue]

    /// The tool as `tools/list` describes it.
    var listing: JSONValue {
        [
            "name": .string(name), "description": .string(description),
            "inputSchema": [
                "type": "object",
                "properties": .object(
                    Dictionary(parameters.map { ($0.name, $0.schema) }, uniquingKeysWith: { first, _ in first })),
                "required": .array(parameters.filter(\.required).map { .string($0.name) }),
            ],
            "annotations": ["readOnlyHint": .bool(!writes), "destructiveHint": .bool(destructive)],
        ]
    }
    /// A tool's answer as one block of JSON text.
    static func text(_ value: JSONValue) -> [JSONValue] { [["type": "text", "text": .string(value.line)]] }

    static let all = reading + lookups + writing + drafts + status
}

extension JSONValue {
    /// A required string argument.
    func text(_ key: String) throws -> String {
        guard let value = self[key]?.string, !value.isEmpty else { throw MCPError("Missing `\(key)`.") }
        return value
    }
    /// The `limit` argument, at least 1; nil when the caller set none.
    var limit: Int? { self["limit"]?.int.map { max(1, $0) } }
}
