import AppKit
import Foundation
import ParleyDomain
import Testing

@testable import Parley

struct MCPMentionsTests {
    @Test func aMentionCoversItsNameInUTF16Units() throws {
        // The emoji is two UTF-16 units, as Google Chat counts it.
        let ranges = try MCPMentions.ranges(in: "🙂 hi @Maria Chen!", [(id: "maria", name: "Maria Chen")])
        #expect(ranges == [TextStyleRange(style: .mention(userID: "maria"), start: 6, length: 11)])
    }
    @Test func aRepeatedNameTakesTheNextPlaceEachTime() throws {
        let ranges = try MCPMentions.ranges(
            in: "@Alex and @Alex", [(id: "one", name: "Alex"), (id: "two", name: "Alex")])
        #expect(ranges.map(\.start) == [0, 10])
        #expect(ranges.map(\.style) == [.mention(userID: "one"), .mention(userID: "two")])
    }
    @Test func everyoneIsMentionedByItsOwnID() throws {
        let ranges = try MCPMentions.ranges(in: "@all standup", [(id: "@all", name: "all")])
        #expect(ranges == [TextStyleRange(style: .mention(userID: TextStyleRange.everyone), start: 0, length: 4)])
    }
    @Test func aNameTheTextLacksIsAnError() {
        #expect(throws: MCPError.self) { try MCPMentions.ranges(in: "hello Maria", [(id: "maria", name: "Maria")]) }
        // In order: the second mention is looked for after the first.
        #expect(throws: MCPError.self) {
            try MCPMentions.ranges(in: "@Alex @Maria", [(id: "maria", name: "Maria"), (id: "alex", name: "Alex")])
        }
        #expect(throws: MCPError.self) { try MCPMentions.ranges(in: "@Maria", [(id: "", name: "Maria")]) }
    }
    @Test func noMentionsLeavePlainText() throws {
        #expect(try MCPMentions.ranges(in: "@Maria is only text", argument: nil).isEmpty)
    }
}

/// Adding Parley to an AI tool with the tool's own command.
struct MCPClientTests {
    @Test func eachToolGetsItsOwnAddCommandForEveryProject() {
        let run = ["--", "/Apps/Parley", "--mcp"]
        #expect(
            MCPClient.claude.commands(executable: "/Apps/Parley") == [
                ["mcp", "remove", "--scope", "user", "google-chat"],
                ["mcp", "add", "--scope", "user", "google-chat"] + run,
            ])
        #expect(MCPClient.codex.commands(executable: "/Apps/Parley") == [["mcp", "add", "google-chat"] + run])
        #expect(
            MCPClient.antigravity.commands(executable: "/Apps/Parley") == [
                ["mcp", "remove", "google-chat"], ["mcp", "add", "google-chat"] + run,
            ])
        for client in MCPClient.allCases { #expect(NSImage(named: client.icon) != nil, "\(client) has no icon") }
        #expect(
            MCPClient.openCode.commands(executable: "/Apps/Parley") == [
                ["mcp", "add", "--global", "google-chat"] + run
            ])
    }
    @Test func aToolCountsAsInstalledOnceItsFileNamesThisCopyOfParley() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: home.appending(path: ".codex"), withIntermediateDirectories: true)
        #expect(!MCPClient.codex.isInstalled(executable: "/Apps/Parley", home: home))
        let entry = "[mcp_servers.google-chat]\ncommand = \"/Apps/Parley\"\nargs = [\"--mcp\"]\n"
        try entry.write(to: MCPClient.codex.configuration(home: home), atomically: true, encoding: .utf8)
        #expect(MCPClient.codex.isInstalled(executable: "/Apps/Parley", home: home))
        #expect(!MCPClient.codex.isInstalled(executable: "/Other/Parley", home: home))
        #expect(!MCPClient.claude.isInstalled(executable: "/Apps/Parley", home: home))
    }
    @Test func aFailedOrMissingToolIsAnError() async throws {
        try await MCPClient.run("true", [])
        await #expect(throws: MCPError("oops")) { try await MCPClient.run("sh", ["-c", "echo oops; exit 3"]) }
        await #expect(throws: MCPError("Parley couldn't find the `no-such-tool-xyz` command. Is it installed?")) {
            try await MCPClient.run("no-such-tool-xyz", [])
        }
    }
}
