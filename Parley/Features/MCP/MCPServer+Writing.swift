import Foundation
import ParleyDomain

extension MCPTool {
    /// The tools that send or change something, and the one that opens the app.
    static let writing: [MCPTool] = [
        MCPTool(
            name: "sign_in",
            description:
                "Opens the Parley app, where the person signs in to Google Chat. Use it when a tool answers that "
                + "Parley is not signed in.",
            needsSession: false,
            run: { server, _ in
                server.openApp()
                return text(["opened": true])
            }),
        MCPTool(
            name: "list_threads",
            description: "A space's threads that have replies, newest reply first, with each one's unread count. Like "
                + "opening the thread list in Google Chat, it marks that list as seen.",
            parameters: [.conversation], writes: true,
            run: { server, arguments in
                let threads = try await server.backend.threads(
                    in: ConversationID(try arguments.text("conversation_id")))
                return text(.array(threads.map(MCPJSON.thread)))
            }),
        MCPTool(
            name: "send_message",
            description: "Sends a message as the signed-in person, with files when `files` names some. With "
                + "`thread_id` it replies in that thread; without it, it posts to the conversation, which in a space "
                + "starts a new thread. Other people see it at once, unless `send_at` schedules it. An @name in the "
                + "text notifies nobody unless `mentions` names that person.",
            parameters: [
                .conversation,
                .string(
                    "text",
                    "The message, in Markdown: **bold**, *italic*, ~~strike~~, `code`, fenced code blocks, - and 1. "
                        + "lists, > quotes and [label](https://…) links. It may be empty when there are files."),
                .plain, .string("thread_id", "Reply in this thread."), .mentions,
                .strings("files", "Paths of files on this Mac to send with the message."),
                .string(
                    "quote_message_id",
                    "Quote this message of the same conversation above the text, as a reply to it."),
                .string(
                    "send_at",
                    "Send it later, at this time with its zone, such as 2026-01-31T09:00:00-05:00. Not with files or a quote."
                ),
            ], writes: true, run: { try await $0.sendMessage($1) }),
        MCPTool(
            name: "edit_message",
            description:
                "Replaces the text of a message the signed-in person sent, in Markdown as send_message reads it. "
                + "Formatting the old text had is not kept, attachments are.",
            parameters: [.conversation, .message, .thread, .markdown, .plain, .mentions],
            writes: true, run: { try await $0.editMessage($1) }),
        MCPTool(
            name: "delete_message",
            description: "Deletes a message the signed-in person sent, for everyone. It can't be brought back.",
            parameters: [.conversation, .message, .thread], writes: true, destructive: true,
            run: { try await $0.deleteMessage($1) }),
        MCPTool(
            name: "open_direct_message",
            description:
                "The direct message with one person, or the group conversation with several. Google Chat creates "
                + "it when there is none yet. Returns the conversation to send to.",
            parameters: [.strings("person_ids", "Ids from search_people or list_members.", required: true)],
            writes: true,
            run: { server, arguments in
                let ids = (arguments["person_ids"]?.array ?? []).compactMap(\.string)
                guard !ids.isEmpty else { throw MCPError("Missing `person_ids`.") }
                return text(
                    MCPJSON.conversation(try await server.backend.directMessage(with: ids.map { PersonID($0) })))
            }),
        MCPTool(
            name: "set_reaction",
            description: "Adds an emoji reaction to a message as the signed-in person, or removes it.",
            parameters: [
                .message, .string("emoji", "One emoji, such as 👍.", required: true),
                .boolean("present", "False removes the reaction. Default true."),
            ], writes: true,
            run: { server, arguments in
                try await server.backend.setReaction(
                    try arguments.text("emoji"), custom: nil, for: MessageID(try arguments.text("message_id")),
                    present: arguments["present"]?.bool ?? true)
                return text(["ok": true])
            }),
        MCPTool(
            name: "set_starred",
            description: "Stars a message for the signed-in person, or unstars it. Nobody else sees stars.",
            parameters: [.message, .boolean("starred", "False unstars it. Default true.")], writes: true,
            run: { server, arguments in
                try await server.backend.setStarred(
                    arguments["starred"]?.bool ?? true, for: MessageID(try arguments.text("message_id")))
                return text(["ok": true])
            }),
        MCPTool(
            name: "mark_unread",
            description: "Marks a conversation unread for the signed-in person, from its newest message or from "
                + "`message_id` on, so it shows as unread until they open it.",
            parameters: [.conversation, .string("message_id", "Unread from this message on."), .thread],
            writes: true,
            run: { server, arguments in
                if arguments["message_id"]?.string?.isEmpty == false {
                    try await server.backend.markUnread(from: try await server.loaded(arguments))
                } else {
                    try await server.backend.markUnread(ConversationID(try arguments.text("conversation_id")))
                }
                return text(["ok": true])
            }),
        MCPTool(
            name: "mark_read", description: "Marks a conversation read on every device of the signed-in person.",
            parameters: [.conversation], writes: true,
            run: { server, arguments in
                try await server.backend.markRead(ConversationID(try arguments.text("conversation_id")))
                return text(["ok": true])
            }),
    ]
}

extension MCPServer {
    func sendMessage(_ arguments: JSONValue) async throws -> [JSONValue] {
        let conversation = ConversationID(try arguments.text("conversation_id"))
        let thread = arguments["thread_id"]?.string.map { ThreadID($0) }
        let (text, formatting) = try MCPMarkdown.message(arguments)
        let paths = (arguments["files"]?.array ?? []).compactMap(\.string)
        guard !text.isEmpty || !paths.isEmpty else { throw MCPError("Missing `text`.") }
        let quoted = arguments["quote_message_id"]?.string.flatMap { $0.isEmpty ? nil : $0 }
        if let time = arguments["send_at"]?.string, !time.isEmpty {
            guard paths.isEmpty, quoted == nil else {
                throw MCPError("A scheduled message can't carry files or a quote. Nothing was sent.")
            }
            return try await schedule((text, formatting), at: time, in: conversation, thread: thread)
        }
        var quoting: QuotedMessage?
        if let quoted {
            var target: [String: JSONValue] = [
                "conversation_id": .string(conversation.rawValue), "message_id": .string(quoted),
            ]
            target["thread_id"] = arguments["thread_id"]
            let message = try await loaded(.object(target))
            quoting = QuotedMessage(
                sender: message.sender.name, text: message.text, id: message.id,
                lastUpdateMicros: message.lastUpdateMicros)
        }
        // Every file is checked before the first upload, so a bad path sends nothing.
        let files = try paths.map {
            try Attachment.localFile(at: URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath))
        }
        var uploads: [Attachment] = []
        for file in files { uploads.append(try await backend.upload(file, to: conversation, thread: thread)) }
        let sent = try await backend.send(
            MessageDraft(
                text: text, localID: "local-\(UUID())", formatting: formatting, uploads: uploads, quoting: quoting),
            to: conversation, thread: thread)
        return MCPTool.text(MCPJSON.message(sent))
    }

    /// The person's own message, loaded now, or the reason the tool won't touch it.
    private func own(_ arguments: JSONValue, to action: String) async throws -> Message {
        let message = try await loaded(arguments)
        guard message.sender.id == (try await signedIn()).id, !message.isSystem, !message.tombstone else {
            throw MCPError("Only a message the signed-in person sent can be \(action). Nothing was changed.")
        }
        return message
    }
    func editMessage(_ arguments: JSONValue) async throws -> [JSONValue] {
        _ = try arguments.text("text")
        let (text, formatting) = try MCPMarkdown.message(arguments)
        let message = try await own(arguments, to: "edited")
        try await backend.edit(message.id, text: text, formatting: formatting)
        return MCPTool.text(["ok": true])
    }
    func deleteMessage(_ arguments: JSONValue) async throws -> [JSONValue] {
        try await backend.deleteMessage(try await own(arguments, to: "deleted").id)
        return MCPTool.text(["ok": true])
    }
}
