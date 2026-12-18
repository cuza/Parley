import Foundation
import ParleyDomain
import Testing

@testable import Parley

/// The MCP server's Markdown, links, unread, quotes, presence, status, drafts, scheduling, reactions and mark unread.
struct MCPMoreToolsTests {
    private static func call(_ server: MCPServer, _ tool: String, _ arguments: JSONValue = [:]) async -> (
        JSONValue, failed: Bool
    ) { await MCPServerTests.call(server, tool, arguments) }

    // MARK: Markdown

    @Test func markdownBecomesTextAndRangesInUTF16Units() {
        let parsed = MCPMarkdown.parse("👍 **bold** and *it* ~~no~~ `x_y` [site](https://a.b/c) snake_case_name")
        #expect(parsed.text == "👍 bold and it no x_y site snake_case_name")
        #expect(
            parsed.formatting == [
                TextStyleRange(style: .bold, start: 3, length: 4),
                TextStyleRange(style: .italic, start: 12, length: 2),
                TextStyleRange(style: .strike, start: 15, length: 2),
                TextStyleRange(style: .code, start: 18, length: 3),
                TextStyleRange(style: .link(URL(string: "https://a.b/c")!), start: 22, length: 4),
            ])
    }
    @Test func listsQuotesHeadingsAndCodeBlocksAreLineStyles() {
        let parsed = MCPMarkdown.parse(
            "# Plan\n- one\n- **two**\n1. first\n  - nested\n> said\n```swift\nlet a = 1 * 2 * 3\n```")
        #expect(parsed.text == "Plan\none\ntwo\nfirst\nnested\nsaid\nlet a = 1 * 2 * 3")
        #expect(
            parsed.formatting.map(\.style) == [
                .bold, .listItem, .bold, .listItem, .list(level: 0, number: 1), .list(level: 1, number: nil), .quote,
                .codeBlock,
            ])
        #expect(
            parsed.formatting[1] == TextStyleRange(style: .listItem, start: 5, length: 4), "a line with its newline")
        #expect(parsed.formatting.last == TextStyleRange(style: .codeBlock, start: 31, length: 17))
    }
    @Test func marksThatEncloseNothingStayAsTyped() {
        for text in ["2 * 3 * 4", "a ** b", "cost: $5 _ or _ more", "[not a link](ftp://x)", "`"] {
            let parsed = MCPMarkdown.parse(text)
            #expect(parsed.text == text && parsed.formatting.isEmpty, "\(text)")
        }
    }
    @Test func aMessageIsSentFormattedWithItsMentionsOverTheStrippedText() async {
        let fake = FakeBackend()
        let server = MCPServerTests.server(fake)
        let sent = await Self.call(
            server, "send_message",
            [
                "conversation_id": "general", "text": "**Heads up** @Maria",
                "mentions": [["id": "maria", "name": "Maria"]],
            ])
        #expect(!sent.failed && sent.0["text"] == "Heads up @Maria")
        #expect(
            await fake.sentDrafts.last?.formatting == [
                TextStyleRange(style: .bold, start: 0, length: 8),
                TextStyleRange(style: .mention(userID: "maria"), start: 9, length: 6),
            ])
        _ = await Self.call(
            server, "send_message", ["conversation_id": "general", "text": "**as typed**", "plain": true])
        #expect(await fake.sentDrafts.last?.text == "**as typed**")
        #expect(await fake.sentDrafts.last?.formatting.isEmpty == true)
    }

    // MARK: Links

    @Test func aLinkToAMessageResolvesToItsIds() async {
        let server = MCPServerTests.server()
        let resolved = await Self.call(
            server, "resolve_link", ["link": "https://chat.google.com/room/AAAA/topicB/messageC?cls=10"])
        #expect(resolved.0["conversation_id"] == "space/AAAA")
        #expect(resolved.0["message_id"] == "space/AAAA/topicB/messageC")
        #expect(resolved.0["thread_id"] == "space/AAAA/topicB/topicB")
        #expect((await Self.call(server, "resolve_link", ["link": "https://example.com/room/AAAA"])).failed)
    }
    @Test func conversationsAndMessagesCarryTheirLink() async {
        let listed = await Self.call(MCPServerTests.server(), "list_conversations", ["limit": 1]).0
        #expect(listed.array?.first?["link"]?.string?.hasPrefix("https://chat.google.com/") == true)
        let message = Message(
            id: "space/AAAA/topicB/messageC", conversationID: "space/AAAA", sender: Person(id: "a", name: "A"),
            text: "hi", createdAt: .now)
        #expect(MCPJSON.message(message)["link"] == "https://chat.google.com/room/AAAA/topicB/messageC?cls=10")
    }

    // MARK: Unread, reactions, presence

    @Test func unreadConversationsComeWithTheirUnreadMessages() async throws {
        let fake = FakeBackend()
        let unread = await Self.call(MCPServerTests.server(fake), "list_unread").0.array ?? []
        let expected = try await fake.conversations().filter { $0.unread > 0 }
        #expect(!unread.isEmpty && unread.count == expected.count)
        for conversation in unread {
            let count = conversation["messages"]?.array?.count ?? 0
            #expect(count > 0 && count <= (conversation["unread"]?.int ?? 0), "\(conversation["name"] ?? .null)")
        }
        let after = try await fake.conversations().filter { $0.unread > 0 }
        #expect(after.count == expected.count, "nothing was marked read")
    }
    @Test func reactionsListWhoReacted() async throws {
        let server = MCPServerTests.server()
        let page = await Self.call(server, "read_messages", ["conversation_id": "design"]).0
        let reacted = try #require(page["messages"]?.array?.first { $0["reactions"]?["✨"] != nil })
        let reactions = await Self.call(
            server, "list_reactions", ["conversation_id": "design", "message_id": reacted["id"] ?? .null])
        let people = reactions.0.array?.first { $0["emoji"] == "✨" }?["people"]?.array?.compactMap { $0["id"]?.string }
        #expect(people?.sorted() == ["alex", "me"])
    }
    @Test func presenceAnswersForThePeopleAsked() async {
        let presence = await Self.call(MCPServerTests.server(), "get_presence", ["person_ids": ["maria", "nobody"]])
        #expect(!presence.failed && presence.0.array?.count == 1)
        #expect(presence.0.array?.first?["id"] == "maria" && presence.0.array?.first?["presence"] == "Active")
    }

    // MARK: Changes

    @Test func statusChangesAreSavedAndAnEmptyCallIsRefused() async {
        let fake = FakeBackend()
        let server = MCPServerTests.server(fake)
        let muted = await Self.call(
            server, "set_status", ["do_not_disturb_minutes": 120, "status_text": "Focus", "status_minutes": 60])
        #expect(muted.0["availability"] == "do not disturb" && muted.0["status"] == "💬 Focus")
        guard case .doNotDisturb(let until) = await fake.ownStatus.availability else {
            Issue.record("not in Do Not Disturb")
            return
        }
        #expect(abs(until.timeIntervalSinceNow - 7200) < 5)
        #expect((await Self.call(server, "set_status", ["do_not_disturb_minutes": 0])).0["availability"] == "automatic")
        #expect((await Self.call(server, "set_status")).failed)
    }
    @Test func aQuoteNamesTheMessageItRepliesTo() async throws {
        let fake = FakeBackend()
        let server = MCPServerTests.server(fake)
        let page = await Self.call(server, "read_messages", ["conversation_id": "alex"]).0
        let target = try #require(page["messages"]?.array?.first)
        let sent = await Self.call(
            server, "send_message",
            ["conversation_id": "alex", "text": "yes", "quote_message_id": target["id"] ?? .null])
        #expect(!sent.failed)
        #expect(await fake.sentDrafts.last?.quoting?.id?.rawValue == target["id"]?.string)
        #expect(await fake.sentDrafts.last?.quoting?.text == target["text"]?.string)
    }
    @Test func aScheduledMessageIsSavedNotSentAndCanBeCancelled() async {
        let fake = FakeBackend()
        let server = MCPServerTests.server(fake)
        let before = await fake.scheduled().count
        let time = Date.now.addingTimeInterval(3600).formatted(.iso8601)
        let scheduled = await Self.call(
            server, "send_message", ["conversation_id": "general", "text": "**later**", "send_at": .string(time)])
        #expect(!scheduled.failed && scheduled.0["kind"] == "scheduled" && scheduled.0["text"] == "later")
        #expect(await fake.sentDrafts.isEmpty)
        #expect(await fake.scheduled().count == before + 1)
        let listed = await Self.call(server, "list_drafts").0.array ?? []
        #expect(listed.contains { $0["id"] == scheduled.0["id"] && $0["send_at"] != nil })
        #expect(!(await Self.call(server, "delete_draft", ["draft_id": scheduled.0["id"] ?? .null])).failed)
        #expect(await fake.scheduled().count == before)
        for bad in ["yesterday", Date.now.addingTimeInterval(-60).formatted(.iso8601)] {
            let refused = await Self.call(
                server, "send_message", ["conversation_id": "general", "text": "x", "send_at": .string(bad)])
            #expect(refused.failed && refused.0.string?.contains("Nothing was sent") == true)
        }
        #expect(await fake.sentDrafts.isEmpty)
    }
    @Test func aDraftReplacesTheOneAlreadyInThatMessageField() async {
        let fake = FakeBackend()
        let server = MCPServerTests.server(fake)
        let first = await Self.call(server, "save_draft", ["conversation_id": "general", "text": "one"])
        let second = await Self.call(server, "save_draft", ["conversation_id": "general", "text": "two"])
        #expect(!first.failed && first.0["kind"] == "draft" && first.0["id"] == second.0["id"])
        #expect(
            await fake.drafts().filter { $0.conversationID == "general" && $0.threadID == nil }.map(\.text) == ["two"])
        #expect(await fake.sentDrafts.isEmpty)
    }
    @Test func markUnreadMarksTheConversation() async throws {
        let fake = FakeBackend()
        let server = MCPServerTests.server(fake)
        _ = await Self.call(server, "mark_read", ["conversation_id": "design"])
        #expect(!(await Self.call(server, "mark_unread", ["conversation_id": "design"])).failed)
        #expect(try await fake.conversations().first { $0.id == "design" }?.unread ?? 0 > 0)
    }
}
