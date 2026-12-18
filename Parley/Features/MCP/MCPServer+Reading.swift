import Foundation
import ParleyDomain

extension MCPTool {
    /// The tools that only read. `list_threads` is with the others: reading that list marks it seen.
    static let reading: [MCPTool] = [
        MCPTool(
            name: "whoami",
            description: "The signed-in person: the `sender` name that marks their own messages, their id and email.",
            run: { server, _ in text(MCPJSON.person(try await server.signedIn())) }),
        MCPTool(
            name: "list_conversations",
            description: "The person's direct messages, group conversations and spaces, most recent activity first.",
            parameters: [
                .string("query", "Only conversations whose name contains this text."),
                .boolean("unread_only", "Only conversations with unread messages."),
                Parameter(name: "limit", kind: .integer, description: "The most to return. Default 50."),
            ], run: { try await $0.listConversations($1) }),
        MCPTool(
            name: "read_messages",
            description:
                "A conversation's messages, newest first, starting with the newest. In a space each message is a "
                + "thread's first message, with `replies` counting the rest: pass its `thread_id` to read them.",
            parameters: [
                .conversation, .string("thread_id", "Read this thread's replies instead."),
                .boolean(
                    "older",
                    "The messages before the ones last read from this conversation or thread. Use it while `has_older` is true."
                ), .limit,
            ], run: { try await $0.readMessages($1) }),
        MCPTool(
            name: "read_around",
            description:
                "The page of a conversation around one message, for the context of a search result, a mention or a "
                + "starred message. read_messages with `older` then continues back from this page.",
            parameters: [.conversation, .message], run: { try await $0.readAround($1) }),
        MCPTool(
            name: "search_messages",
            description: "Messages matching a text query, in every conversation or in one.",
            parameters: [
                .string("query", "The text to search for.", required: true),
                .string("conversation_id", "Search only this conversation."), .cursor, .limit,
            ], run: { try await $0.searchMessages($1) }),
        MCPTool(
            name: "list_mentions",
            description:
                "Messages that mention the signed-in person, newest first. Empty on a personal Google account.",
            parameters: [.cursor, .limit], run: { try await $0.shortcut(.mentions, $1) }),
        MCPTool(
            name: "list_starred",
            description: "Messages the signed-in person starred, newest first. Empty on a personal Google account.",
            parameters: [.cursor, .limit], run: { try await $0.shortcut(.starred, $1) }),
        MCPTool(
            name: "read_attachment",
            description:
                "One of a message's attachments. A picture comes back as an image, small unless `full`; a text file "
                + "as its text; any other file is saved on this Mac and its path returned.",
            parameters: [
                .conversation, .message, .thread,
                Parameter(name: "index", kind: .integer, description: "The attachment's `index`. Default 0."),
                .boolean("full", "The picture at full size instead of its preview."),
            ], run: { try await $0.readAttachment($1) }),
        MCPTool(
            name: "list_members", description: "Everyone who has joined a conversation.",
            parameters: [.conversation],
            run: { server, arguments in
                let members = try await server.backend.members(
                    of: ConversationID(try arguments.text("conversation_id")))
                return text(.array(members.map(MCPJSON.person)))
            }),
        MCPTool(
            name: "search_people",
            description:
                "People in the organization's directory or in the person's conversations, matching a name or an "
                + "email address.",
            parameters: [.string("query", "A name or email address, or part of one.", required: true)],
            run: { try await $0.searchPeople($1) }),
        MCPTool(
            name: "get_person",
            description:
                "One person's profile: job title, time zone and local time, managers, direct reports, the calendar "
                + "events and email threads recently shared with them, and the files they shared. A part Google does not "
                + "share is left out.",
            parameters: [
                .string("id", "The person's id, from search_people or list_members.", required: true),
                .string("email", "Their email address. Without it there is no job title or time zone."),
                .string("name", "Their name, which helps find the job title."),
            ], run: { try await $0.getPerson($1) }),
    ]
}

extension MCPServer {
    func listConversations(_ arguments: JSONValue) async throws -> [JSONValue] {
        let query = (arguments["query"]?.string ?? "").lowercased()
        let unreadOnly = arguments["unread_only"]?.bool ?? false
        listed = true
        let conversations = try await backend.conversations()
            .filter {
                $0.hidden == nil && (query.isEmpty || $0.name.lowercased().contains(query))
                    && (!unreadOnly || $0.unread > 0)
            }
            .sorted { ($0.activity ?? .distantPast) > ($1.activity ?? .distantPast) }
            .prefix(arguments.limit ?? 50)
        return MCPTool.text(.array(conversations.map(MCPJSON.conversation)))
    }

    /// A page newest first, cut to `limit`. What the cut leaves is held, and `older` returns it before asking the backend
    /// for the page before, so a limit never skips a message.
    func readMessages(_ arguments: JSONValue) async throws -> [JSONValue] {
        let conversation = ConversationID(try arguments.text("conversation_id"))
        let thread = arguments["thread_id"]?.string.map { ThreadID($0) }
        let older = arguments["older"]?.bool == true
        let key = "\(conversation.rawValue)|\(thread?.rawValue ?? "")"
        var (messages, more, oldest) = older ? held[key] ?? ([], true, nil) : ([], true, nil)
        if messages.isEmpty {
            let page = try await backend.messages(
                in: conversation, thread: thread, before: older ? oldest ?? .now : nil)
            messages = page.messages.sorted { $0.createdAt > $1.createdAt }
            more = page.hasMore
            oldest = messages.last?.createdAt ?? oldest
        }
        let shown = messages.prefix(arguments.limit ?? messages.count)
        let rest = Array(messages.dropFirst(shown.count))
        held[key] = (rest, more, oldest)
        return MCPTool.text([
            "messages": .array(shown.map(MCPJSON.message)), "has_older": .bool(!rest.isEmpty || more),
        ])
    }

    func readAround(_ arguments: JSONValue) async throws -> [JSONValue] {
        let conversation = ConversationID(try arguments.text("conversation_id"))
        let page = try await backend.messages(around: MessageID(try arguments.text("message_id")), in: conversation)
        held["\(conversation.rawValue)|"] = nil  // the backend's place moved to this page
        return MCPTool.text([
            "messages": .array(page.messages.sorted { $0.createdAt > $1.createdAt }.map(MCPJSON.message)),
            "has_older": .bool(page.hasMore), "has_newer": .bool(page.hasNewer),
        ])
    }

    func searchMessages(_ arguments: JSONValue) async throws -> [JSONValue] {
        let query = try arguments.text("query")
        let filters = SearchFilters(saidIn: arguments["conversation_id"]?.string.map { [ConversationID($0)] } ?? [])
        return try await paged(arguments) { [backend] cursor in
            try await backend.searchMessages(matching: query, filters: filters, cursor: cursor)
        }
    }
    func shortcut(_ shortcut: Shortcut, _ arguments: JSONValue) async throws -> [JSONValue] {
        try await paged(arguments) { [backend] cursor in try await backend.shortcut(shortcut, cursor: cursor) }
    }
    /// One of Google's pages, cut to `limit`. A cut page's cursor is "skip:<shown>:<the page's own cursor>": the next call
    /// reads the same page again and continues inside it, so a limit never skips a message.
    private func paged(_ arguments: JSONValue, _ fetch: (String?) async throws -> SearchPage) async throws
        -> [JSONValue]
    {
        var cursor = arguments["cursor"]?.string
        var skip = 0
        if let given = cursor, given.hasPrefix("skip:") {
            let parts = given.dropFirst(5).split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            skip = max(0, Int(parts.first ?? "") ?? 0)
            cursor = parts.count > 1 && !parts[1].isEmpty ? String(parts[1]) : nil
        }
        let page = try await fetch(cursor)
        let shown = page.messages.dropFirst(skip).prefix(arguments.limit ?? page.messages.count)
        var json: [String: JSONValue] = ["messages": .array(shown.map(MCPJSON.message))]
        let next = skip + shown.count
        json["cursor"] =
            next < page.messages.count ? .string("skip:\(next):\(cursor ?? "")") : page.cursor.map { .string($0) }
        return MCPTool.text(.object(json))
    }

    func searchPeople(_ arguments: JSONValue) async throws -> [JSONValue] {
        // Google's directory, then the people in my conversations, which the backend only knows once they are loaded.
        let query = try arguments.text("query")
        if !listed {
            _ = try await backend.conversations()
            listed = true
        }
        var seen: Set<PersonID> = []
        let found =
            ((try? await backend.searchDirectory(matching: query)) ?? [])
            + (try await backend.searchPeople(matching: query))
        return MCPTool.text(.array(found.filter { seen.insert($0.id).inserted }.map(MCPJSON.person)))
    }

    func getPerson(_ arguments: JSONValue) async throws -> [JSONValue] {
        let id = PersonID(try arguments.text("id"))
        let email = arguments["email"]?.string
        let name = arguments["name"]?.string ?? ""
        // Three services answer; the title and the time zone are each left out when theirs has nothing to say.
        func jobTitle() async -> String? {
            guard let email else { return nil }
            return try? await backend.jobTitle(email: email, name: name)
        }
        func timeZone() async -> TimeZone? {
            guard let email else { return nil }
            return try? await backend.timeZone(email: email)
        }
        async let details = backend.personDetails(id: id, email: email)
        async let title = jobTitle()
        async let zone = timeZone()
        var json = MCPJSON.details(try await details)
        json["id"] = .string(id.rawValue)
        json["email"] = email.map { .string($0) }
        json["title"] = await title.map { .string($0) }
        if let zone = await zone {
            json["time_zone"] = .string(zone.identifier)
            json["local_time"] = .string(Date.now.formatted(Date.ISO8601FormatStyle(timeZone: zone)))
        }
        return MCPTool.text(.object(json))
    }

    /// The message a tool was pointed at, loaded now: from the page around it, or for a reply from its thread's pages.
    /// Loading it is also what lets the backend keep its attachments and quote through an edit.
    func loaded(_ arguments: JSONValue) async throws -> Message {
        let id = MessageID(try arguments.text("message_id"))
        let conversation = ConversationID(try arguments.text("conversation_id"))
        held["\(conversation.rawValue)|"] = nil  // the backend's place moves to the page around it
        if let found = try await backend.messages(around: id, in: conversation).messages.first(where: { $0.id == id }) {
            return found
        }
        if let thread = arguments["thread_id"]?.string.map({ ThreadID($0) }) {
            held["\(conversation.rawValue)|\(thread.rawValue)"] = nil
            var page = try await backend.messages(in: conversation, thread: thread, before: nil)
            for _ in 0..<5 {  // ponytail: the newest pages of a thread only. A reply further back is not found.
                if let found = page.messages.first(where: { $0.id == id }) { return found }
                guard page.hasMore, let oldest = page.messages.map(\.createdAt).min() else { break }
                page = try await backend.messages(in: conversation, thread: thread, before: oldest)
            }
        }
        throw MCPError(
            "That message could not be loaded. Check its `conversation_id`, and pass its `thread_id` when it has one.")
    }

    func readAttachment(_ arguments: JSONValue) async throws -> [JSONValue] {
        let message = try await loaded(arguments)
        let index = arguments["index"]?.int ?? 0
        guard message.attachments.indices.contains(index) else {
            throw MCPError(
                "That message has \(message.attachments.count) attachments; there is none at index \(index).")
        }
        let attachment = message.attachments[index]
        guard [.image, .video, .file, .voice].contains(attachment.kind) else {  // a link, a call or a card: nothing to download
            var json: [String: JSONValue] = [
                "kind": .string(attachment.kind.rawValue), "name": .string(attachment.name),
            ]
            json["url"] = attachment.url.map { .string($0.absoluteString) }
            return MCPTool.text(.object(json))
        }
        let preview = attachment.kind == .image && arguments["full"]?.bool != true
        let data = try await backend.attachmentData(attachment, thumbnail: preview)
        if attachment.kind == .image, let type = MCPFiles.imageType(data) {
            guard data.count <= MCPFiles.largestInline else {
                throw MCPError(
                    "That picture is \(data.count / 1_000_000) MB, too large to return. Read it without `full`.")
            }
            return [["type": "image", "data": .string(data.base64EncodedString()), "mimeType": .string(type)]]
        }
        if MCPFiles.isText(attachment.contentType), data.count <= MCPFiles.largestText,
            let text = String(data: data, encoding: .utf8)
        {
            return [["type": "text", "text": .string(text)]]
        }
        let saved = try MCPFiles.save(data, named: attachment.name)
        return MCPTool.text([
            "saved_to": .string(saved.path), "name": .string(attachment.name),
            "content_type": .string(attachment.contentType), "bytes": .number(Double(data.count)),
        ])
    }
}
