import Foundation
import ParleyDomain
import Synchronization
import Testing

@testable import Parley

/// The MCP server on the demo workspace: what it offers under each setting, and what its tools do.
struct MCPServerTests {
    static let everything = MCPSettings(enabled: true, allowsChanges: true)
    static func server(_ fake: FakeBackend = FakeBackend(), settings: MCPSettings = everything) -> MCPServer {
        MCPServer(backend: fake, settings: { settings })
    }
    /// One request's reply.
    static func ask(_ server: MCPServer, _ method: String, _ params: JSONValue = [:]) async -> JSONValue {
        let request: JSONValue = ["jsonrpc": "2.0", "id": 1, "method": .string(method), "params": params]
        return await server.handle(request.line).last ?? .null
    }
    /// A tool's answer: its JSON, or its message when it failed.
    static func call(_ server: MCPServer, _ tool: String, _ arguments: JSONValue = [:]) async -> (
        JSONValue, failed: Bool
    ) {
        let result = await ask(server, "tools/call", ["name": .string(tool), "arguments": arguments])["result"]
        let text = result?["content"]?.array?.first?["text"]?.string ?? ""
        let failed = result?["isError"]?.bool ?? true
        return (failed ? .string(text) : JSONValue(line: text) ?? .string(text), failed)
    }
    static func names(_ server: MCPServer) async -> [String] {
        (await ask(server, "tools/list")["result"]?["tools"]?.array ?? []).compactMap { $0["name"]?.string }
    }
    static func ids(_ answer: JSONValue) -> [String] {
        (answer["messages"]?.array ?? []).compactMap { $0["id"]?.string }
    }

    // MARK: The protocol

    @Test func theHandshakeAcceptsTheClientsVersion() async {
        let reply = await Self.ask(Self.server(), "initialize", ["protocolVersion": "2025-03-26"])
        #expect(reply["id"] == 1)
        #expect(reply["result"]?["protocolVersion"] == "2025-03-26")
        #expect(reply["result"]?["capabilities"]?["tools"]?["listChanged"] == true)
    }
    @Test func badJSONAnUnknownMethodAndANotificationAreAnsweredAsJSONRPCSays() async {
        let server = Self.server()
        #expect(await server.handle("not json").first?["error"]?["code"] == -32700)
        #expect(await Self.ask(server, "nope")["error"]?["code"] == -32601)
        #expect(await server.handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#).isEmpty)
    }

    // MARK: Settings

    @Test func theToolListFollowsSettings() async {
        #expect(await Self.names(Self.server(settings: MCPSettings())).isEmpty)
        let reading = await Self.names(Self.server(settings: MCPSettings(enabled: true)))
        #expect(reading.contains("read_messages") && reading.contains("sign_in"))
        #expect(!reading.contains("send_message") && !reading.contains("delete_message"))
        #expect(!reading.contains("list_threads"), "reading the thread list marks it seen")
        let all = await Self.names(Self.server())
        #expect(all.count == MCPTool.all.count && all.contains("send_message"))
    }
    @Test func aCallIsRefusedWhenSettingsDontAllowIt() async {
        let fake = FakeBackend()
        let off = await Self.call(Self.server(fake, settings: MCPSettings()), "list_conversations")
        #expect(off.failed && off.0.string?.contains("Settings") == true)
        let readOnly = Self.server(fake, settings: MCPSettings(enabled: true))
        let sent = await Self.call(readOnly, "send_message", ["conversation_id": "general", "text": "hi"])
        #expect(sent.failed && sent.0.string?.contains("changes are off") == true)
        #expect(await fake.sentDrafts.isEmpty)
        #expect(await Self.call(readOnly, "list_conversations").failed == false)
    }
    @Test func aChangeInSettingsTellsTheClientItsToolListIsStale() async {
        let settings = Mutex(MCPSettings(enabled: true))
        let server = MCPServer(backend: FakeBackend(), settings: { settings.withLock { $0 } })
        _ = await Self.names(server)
        #expect(await server.handle(#"{"jsonrpc":"2.0","id":2,"method":"ping"}"#).count == 1)
        settings.withLock { $0.allowsChanges = true }
        let replies = await server.handle(#"{"jsonrpc":"2.0","id":3,"method":"ping"}"#)
        #expect(replies.first?["method"] == "notifications/tools/list_changed")
        #expect(replies.last?["id"] == 3)
        #expect(await server.handle(#"{"jsonrpc":"2.0","id":4,"method":"ping"}"#).count == 1, "told once")
    }
    @Test func theConfigurationRunsThisAppAsTheServer() {
        let json = JSONValue(
            line: MCPSettings.configuration(executable: "/Applications/Parley.app/Contents/MacOS/Parley"))
        let entry = json?["mcpServers"]?["google-chat"]
        #expect(entry?["command"] == "/Applications/Parley.app/Contents/MacOS/Parley")
        #expect(entry?["args"] == ["--mcp"])
    }

    // MARK: Reading

    @Test func conversationsAreListedAndFilteredByName() async {
        let server = Self.server()
        let all = await Self.call(server, "list_conversations").0.array ?? []
        #expect(all.contains { $0["id"] == "general" && $0["kind"] == "space" })
        let found = await Self.call(server, "list_conversations", ["query": "launch"]).0.array ?? []
        #expect(found.map { $0["id"] } == ["launch"])
        #expect((await Self.call(server, "whoami")).0["id"] == "me")
    }
    @Test func aLimitNeverSkipsOrRepeatsAMessage() async {
        let fake = FakeBackend(longHistory: 120)  // Engineering: three of the fake's pages
        let whole = Self.server(fake)
        var expected: [String] = []
        var answer = await Self.call(whole, "read_messages", ["conversation_id": "engineering"]).0
        expected += Self.ids(answer)
        while answer["has_older"] == true {
            answer = await Self.call(whole, "read_messages", ["conversation_id": "engineering", "older": true]).0
            expected += Self.ids(answer)
        }
        #expect(
            expected.count == 120 && Set(expected).count == expected.count,
            "\(expected.count) messages, \(Set(expected).count) distinct")

        let cut = Self.server(fake)
        var got: [String] = []
        answer = await Self.call(cut, "read_messages", ["conversation_id": "engineering", "limit": 7]).0
        #expect(Self.ids(answer).count == 7)
        got += Self.ids(answer)
        while answer["has_older"] == true, got.count <= expected.count {
            answer = await Self.call(
                cut, "read_messages", ["conversation_id": "engineering", "older": true, "limit": 7]
            ).0
            got += Self.ids(answer)
        }
        #expect(got == expected)
    }
    @Test func aCutSearchPageContinuesInsideIt() async {
        let server = Self.server()
        let whole = Self.ids(await Self.call(server, "search_messages", ["query": "e"]).0)
        #expect(whole.count > 4)
        var got: [String] = []
        var cursor: JSONValue?
        repeat {
            var arguments: [String: JSONValue] = ["query": "e", "limit": 3]
            arguments["cursor"] = cursor
            let answer = await Self.call(server, "search_messages", .object(arguments)).0
            got += Self.ids(answer)
            cursor = answer["cursor"]
        } while cursor != nil && got.count <= whole.count
        #expect(got == whole)
    }
    @Test func aSignedOutSessionSaysWhereToSignIn() async {
        let fake = FakeBackend()
        await fake.simulateSignedOut()
        let opened = Mutex(false)
        let server = MCPServer(backend: fake, settings: { Self.everything }, openApp: { opened.withLock { $0 = true } })
        let answer = await Self.call(server, "list_conversations")
        #expect(answer.failed && answer.0.string?.contains("sign_in") == true)
        #expect((await Self.call(server, "sign_in")).failed == false)
        #expect(opened.withLock { $0 })
        #expect((await Self.call(server, "list_conversations")).failed == false, "signed in again in the app")
    }

    // MARK: Writing

    @Test func aSentMessageCarriesItsMentionsAndIsReadBack() async {
        let fake = FakeBackend()
        let server = Self.server(fake)
        let sent = await Self.call(
            server, "send_message",
            [
                "conversation_id": "general", "text": "ping @Maria",
                "mentions": [["id": "maria", "name": "Maria"]],
            ])
        #expect(!sent.failed && sent.0["mentions"] == ["maria"])
        #expect(await fake.sentDrafts.last?.formatting.first?.start == 5)
        let read = await Self.call(server, "read_messages", ["conversation_id": "general", "limit": 1]).0
        #expect(read["messages"]?.array?.first?["text"] == "ping @Maria")
    }
    @Test func aMentionTheTextLacksSendsNothing() async {
        let fake = FakeBackend()
        let sent = await Self.call(
            Self.server(fake), "send_message",
            ["conversation_id": "general", "text": "ping", "mentions": [["id": "maria", "name": "Maria"]]])
        #expect(sent.failed && sent.0.string?.contains("@Maria") == true)
        #expect(await fake.sentDrafts.isEmpty)
    }
    @Test func aFileIsUploadedAndSentWithTheMessage() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "mcp-\(UUID()).txt")
        try Data("notes".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let fake = FakeBackend()
        let server = Self.server(fake)
        let sent = await Self.call(
            server, "send_message", ["conversation_id": "general", "files": [.string(file.path)]])
        #expect(!sent.failed && sent.0["attachments"]?.array?.first?["name"] == .string(file.lastPathComponent))
        #expect(await fake.sentDrafts.last?.uploads.first?.uploadToken != nil)
        // A path that is no file sends nothing, not even the files before it.
        let bad = await Self.call(
            server, "send_message", ["conversation_id": "general", "files": [.string(file.path), "/nonexistent/file"]])
        #expect(bad.failed)
        #expect(await fake.sentDrafts.count == 1)
        #expect(await fake.uploaded.count == 1)
    }
    @Test func onlyMyOwnMessageIsEditedOrDeleted() async {
        let server = Self.server()
        let mine = await Self.call(server, "send_message", ["conversation_id": "general", "text": "tpyo"]).0
        let id = mine["id"] ?? .null
        let edited = await Self.call(
            server, "edit_message", ["conversation_id": "general", "message_id": id, "text": "typo"])
        #expect(!edited.failed)
        var newest = await Self.call(server, "read_messages", ["conversation_id": "general", "limit": 1]).0
        #expect(newest["messages"]?.array?.first?["text"] == "typo")
        #expect(newest["messages"]?.array?.first?["edited"] == true)

        let page = await Self.call(server, "read_messages", ["conversation_id": "general"]).0
        let theirs = page["messages"]?.array?.first { $0["sender"] != "Dave" && $0["system"] == nil }
        let theirID = try? #require(theirs?["id"])
        for tool in ["edit_message", "delete_message"] {
            let refused = await Self.call(
                server, tool, ["conversation_id": "general", "message_id": theirID ?? .null, "text": "changed"])
            #expect(refused.failed && refused.0.string?.contains("Nothing was changed") == true)
        }
        #expect(
            Self.ids(await Self.call(server, "read_messages", ["conversation_id": "general"]).0)
                .contains(theirID?.string ?? ""))

        #expect(!(await Self.call(server, "delete_message", ["conversation_id": "general", "message_id": id])).failed)
        newest = await Self.call(server, "read_messages", ["conversation_id": "general"]).0
        #expect(!Self.ids(newest).contains(id.string ?? ""))
    }

    // MARK: Attachments

    @Test func aPicturesFormatIsReadFromItsBytes() {
        #expect(MCPFiles.imageType(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])) == "image/png")
        #expect(MCPFiles.imageType(Data([0xFF, 0xD8, 0xFF, 0xE0])) == "image/jpeg")
        #expect(MCPFiles.imageType(Data("RIFF0000WEBPVP8 ".utf8)) == "image/webp")
        #expect(MCPFiles.imageType(Data("%PDF-1.7".utf8)) == nil)
    }
    @Test func aSavedFileKeepsOnlyTheLastPartOfItsName() throws {
        let saved = try MCPFiles.save(Data("x".utf8), named: "../../etc/passwd")
        defer { try? FileManager.default.removeItem(at: saved.deletingLastPathComponent()) }
        #expect(saved.lastPathComponent == "passwd")
        #expect(saved.path.hasPrefix(FileManager.default.temporaryDirectory.appending(path: "Parley MCP").path))
        let nameless = try MCPFiles.save(Data("x".utf8), named: "..")
        defer { try? FileManager.default.removeItem(at: nameless.deletingLastPathComponent()) }
        #expect(nameless.lastPathComponent == "attachment")
    }
}
