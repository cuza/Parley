import Foundation
import ParleyDomain

extension MCPTool {
    /// Reading tools that start from a link, the unread counts or a message's reactions.
    static let lookups: [MCPTool] = [
        MCPTool(
            name: "resolve_link",
            description: "What a Google Chat link points at: its conversation, and for a link to a message its "
                + "`message_id` and `thread_id`, ready for read_around and the other tools.",
            parameters: [.string("link", "A chat.google.com or mail.google.com/chat link.", required: true)],
            run: { try await $0.resolveLink($1) }),
        MCPTool(
            name: "list_unread",
            description: "What the person has not read yet: each unread conversation, most recent first, with its "
                + "unread messages newest first. Nothing is marked read. In a space, unread replies inside threads are "
                + "not included: list_threads shows those.",
            parameters: [
                Parameter(name: "limit", kind: .integer, description: "The most conversations to return. Default 10.")
            ], run: { try await $0.listUnread($1) }),
        MCPTool(
            name: "list_reactions", description: "Who reacted to a message, by emoji.",
            parameters: [.conversation, .message, .thread],
            run: { server, arguments in
                let message = try await server.loaded(arguments)
                var reactions: [JSONValue] = []
                for reaction in message.reactions {
                    let people = try await server.backend.reactors(
                        of: message.id, emoji: reaction.emoji, custom: reaction.custom)
                    reactions.append(["emoji": .string(reaction.emoji), "people": .array(people.map(MCPJSON.person))])
                }
                return text(.array(reactions))
            }),
    ]
}

extension MCPServer {
    func resolveLink(_ arguments: JSONValue) async throws -> [JSONValue] {
        guard let link = URL(string: try arguments.text("link")).flatMap({ ChatLink($0) }) else {
            throw MCPError("That is not a link to a Google Chat conversation or message.")
        }
        let conversation = try await conversation(of: link)
        var json: [String: JSONValue] = ["conversation_id": .string(conversation.rawValue)]
        // A message's id is its conversation, its thread's topic and its own part, as the link carries them.
        if let topic = link.topic, let message = link.message {
            json["message_id"] = .string("\(conversation.rawValue)/\(topic)/\(message)")
            json["thread_id"] = .string("\(conversation.rawValue)/\(topic)/\(topic)")
        }
        return MCPTool.text(.object(json))
    }

    func listUnread(_ arguments: JSONValue) async throws -> [JSONValue] {
        listed = true
        let unread = try await backend.conversations()
            .filter { $0.hidden == nil && $0.unread > 0 }
            .sorted { ($0.activity ?? .distantPast) > ($1.activity ?? .distantPast) }
            .prefix(arguments.limit ?? 10)
        var answer: [JSONValue] = []
        for conversation in unread {
            let page = try await backend.messages(in: conversation.id, thread: nil, before: nil)
            held["\(conversation.id.rawValue)|"] = nil  // the backend's place moved to this page
            // ponytail: the newest `unread` messages of the first page, at most 20. A longer backlog is read with read_messages.
            let newest = page.messages.sorted { $0.createdAt > $1.createdAt }.prefix(min(conversation.unread, 20))
            guard case .object(var json) = MCPJSON.conversation(conversation) else { continue }
            json["messages"] = .array(newest.map(MCPJSON.message))
            answer.append(.object(json))
        }
        return MCPTool.text(.array(answer))
    }
}
