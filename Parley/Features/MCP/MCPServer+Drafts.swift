import Foundation
import ParleyDomain

extension MCPTool {
    /// Drafts and scheduled messages, as Google Chat keeps them for every device.
    static let drafts: [MCPTool] = [
        MCPTool(
            name: "list_drafts",
            description: "The signed-in person's unsent drafts and scheduled messages, each with its `id`.",
            run: { server, _ in
                let drafts = try await server.backend.drafts() + server.backend.scheduled()
                return text(.array(drafts.map(MCPJSON.draft)))
            }),
        MCPTool(
            name: "save_draft",
            description: "Leaves a message in a conversation's message field for the person to review and send "
                + "themselves, in Parley or Google Chat. It replaces the draft already there. Nothing is sent.",
            parameters: [
                .conversation, .string("thread_id", "The thread whose reply field gets the draft."), .markdown, .plain,
            ],
            writes: true, run: { try await $0.saveDraft($1) }),
        MCPTool(
            name: "delete_draft",
            description: "Deletes a draft, or cancels a scheduled message so it is never sent.",
            parameters: [.string("draft_id", "The draft's `id`, from list_drafts.", required: true)], writes: true,
            destructive: true,
            run: { server, arguments in
                let id = try arguments.text("draft_id")
                let all = try await server.backend.drafts() + server.backend.scheduled()
                guard let draft = all.first(where: { $0.id == id }) else {
                    throw MCPError("No draft or scheduled message has that id. Nothing was changed.")
                }
                try await server.backend.deleteDraft(draft)
                return text(["ok": true])
            }),
    ]
}

extension MCPServer {
    func saveDraft(_ arguments: JSONValue) async throws -> [JSONValue] {
        let conversation = ConversationID(try arguments.text("conversation_id"))
        let thread = arguments["thread_id"]?.string.map { ThreadID($0) }
        _ = try arguments.text("text")
        let message = try MCPMarkdown.message(arguments)
        // A message field has one draft: the one already there is replaced.
        let existing = try await backend.drafts().first { $0.conversationID == conversation && $0.threadID == thread }
        let saved = try await backend.saveDraft(
            ServerDraft(
                id: existing?.id ?? "", conversationID: conversation, threadID: thread, text: message.text,
                formatting: message.formatting))
        return MCPTool.text(MCPJSON.draft(saved))
    }
    /// `send_message` with `send_at`: Google sends it at that time.
    func schedule(
        _ message: (text: String, formatting: [TextStyleRange]), at time: String, in conversation: ConversationID,
        thread: ThreadID?
    ) async throws -> [JSONValue] {
        guard let date = try? Date(time, strategy: .iso8601) else {
            throw MCPError("`send_at` is not a time such as 2026-01-31T09:00:00-05:00. Nothing was sent.")
        }
        guard date > .now.addingTimeInterval(60) else {
            throw MCPError("`send_at` must be more than a minute from now. Nothing was sent.")
        }
        let saved = try await backend.saveDraft(
            ServerDraft(
                conversationID: conversation, threadID: thread, text: message.text, formatting: message.formatting,
                schedule: .init(at: date)))
        return MCPTool.text(MCPJSON.draft(saved))
    }
}
