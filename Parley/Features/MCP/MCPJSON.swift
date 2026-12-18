import Foundation
import ParleyDomain

/// What a model needs of Google Chat's things, without the fields only a window draws.
enum MCPJSON {
    /// Times carry the Mac's time zone, so "today" in an answer is the person's today.
    static func time(_ date: Date) -> JSONValue {
        .string(date.formatted(Date.ISO8601FormatStyle(timeZone: .current)))
    }
    static func conversation(_ conversation: Conversation) -> JSONValue {
        var json: [String: JSONValue] = [
            "id": .string(conversation.id.rawValue), "name": .string(conversation.name),
            "kind": .string(conversation.kind.rawValue), "unread": .number(Double(conversation.unread)),
        ]
        json["last_activity"] = conversation.activity.map(time)
        json["link"] = .string(ChatLink.url(conversation.id).absoluteString)
        return .object(json)
    }
    static func person(_ person: Person) -> JSONValue {
        var json: [String: JSONValue] = ["id": .string(person.id.rawValue), "name": .string(person.name)]
        json["email"] = person.email.map { .string($0) }
        return .object(json)
    }
    static func message(_ message: Message) -> JSONValue {
        var json: [String: JSONValue] = [
            "id": .string(message.id.rawValue), "conversation_id": .string(message.conversationID.rawValue),
            "time": time(message.createdAt), "sender": .string(message.sender.name),
            "text": .string(message.tombstone ? "(deleted)" : message.text),
        ]
        // A thread is named by its first message, which carries no thread id of its own.
        let thread = message.threadID ?? (message.replyCount > 0 ? ThreadID(head: message.id) : nil)
        json["thread_id"] = thread.map { .string($0.rawValue) }
        if message.replyCount > 0 { json["replies"] = .number(Double(message.replyCount)) }
        // What the person clicks to see the message in Google Chat or Parley.
        json["link"] = ChatLink.url(message: message.id).map { .string($0.absoluteString) }
        if let quote = message.quote, quote.forwardedFrom == nil {
            json["quotes"] = ["sender": .string(quote.sender), "text": .string(quote.text)]
        }
        if message.isSystem { json["system"] = true }
        if message.edited { json["edited"] = true }
        let mentioned = message.formatting.compactMap { range -> JSONValue? in
            if case .mention(let id?) = range.style { .string(id.rawValue) } else { nil }
        }
        if !mentioned.isEmpty { json["mentions"] = .array(mentioned) }  // the ids of the people its @names notify
        if !message.attachments.isEmpty {
            json["attachments"] = .array(
                message.attachments.enumerated().map { index, attachment in
                    var json: [String: JSONValue] = [
                        "index": .number(Double(index)), "name": .string(attachment.name),
                        "kind": .string(attachment.kind.rawValue),
                    ]
                    json["url"] = attachment.url.map { .string($0.absoluteString) }
                    return .object(json)
                })
        }
        if !message.reactions.isEmpty {
            json["reactions"] = .object(
                Dictionary(
                    message.reactions.map { ($0.emoji, JSONValue.number(Double($0.people.count))) },
                    uniquingKeysWith: { first, _ in first }))
        }
        return .object(json)
    }
    static func draft(_ draft: ServerDraft) -> JSONValue {
        var json: [String: JSONValue] = [
            "id": .string(draft.id), "conversation_id": .string(draft.conversationID.rawValue),
            "text": .string(draft.text), "kind": draft.schedule == nil ? "draft" : "scheduled",
        ]
        json["thread_id"] = draft.threadID.map { .string($0.rawValue) }
        json["send_at"] = draft.schedule.map { time($0.at) }
        if draft.schedule?.failed == true { json["failed"] = true }
        return .object(json)
    }
    static func thread(_ thread: ThreadSummary) -> JSONValue {
        guard case .object(var json) = message(thread.head) else { return .null }
        json["thread_id"] = .string(thread.head.id.rawValue)
        json["replies"] = .number(Double(thread.replyCount))
        json["unread"] = .number(Double(thread.unreadCount))
        json["mentions_me"] = .bool(thread.mentionsMe)
        json["following"] = .bool(thread.following)
        json["last_reply"] = time(thread.lastReply)
        return .object(json)
    }
    /// A person's detailed view; a part Google left empty is left out.
    static func details(_ details: PersonDetails) -> [String: JSONValue] {
        func colleagues(_ people: [PersonDetails.Colleague]) -> JSONValue {
            .array(
                people.map { person in
                    var json: [String: JSONValue] = ["id": .string(person.id.rawValue), "name": .string(person.name)]
                    json["title"] = person.title.map { .string($0) }
                    return .object(json)
                })
        }
        func items(_ items: [PersonDetails.Item]) -> JSONValue {
            .array(
                items.map { item in
                    let kind =
                        switch item.kind {
                        case .event: "event"
                        case .email: "email"
                        case .file: "file"
                        }
                    var json: [String: JSONValue] = [
                        "kind": .string(kind), "title": .string(item.title), "url": .string(item.url.absoluteString),
                    ]
                    json["date"] = item.date.map(time)
                    return .object(json)
                })
        }
        var json: [String: JSONValue] = [:]
        if !details.managers.isEmpty { json["managers"] = colleagues(details.managers) }
        if details.reportCount > 0 || !details.reports.isEmpty {
            json["direct_reports"] = colleagues(details.reports)
            json["direct_report_count"] = .number(Double(max(details.reportCount, details.reports.count)))
        }
        if !details.recent.isEmpty { json["recent_interactions"] = items(details.recent) }
        if !details.files.isEmpty { json["shared_files"] = items(details.files) }
        json["more_shared_files"] = details.moreFiles.map { .string($0.absoluteString) }
        return json
    }
}
