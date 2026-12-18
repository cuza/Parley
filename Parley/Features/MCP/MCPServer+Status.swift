import Foundation
import ParleyDomain

extension MCPTool {
    /// Other people's presence, and the signed-in person's own status.
    static let status: [MCPTool] = [
        MCPTool(
            name: "get_presence",
            description: "Whether people are active, away or in Do Not Disturb now, with the status they set. A person "
                + "Google gives no presence for is left out.",
            parameters: [.strings("person_ids", "Ids from search_people or list_members.", required: true)],
            run: { try await $0.presence($1) }),
        MCPTool(
            name: "set_status",
            description:
                "Changes the signed-in person's own status, which everyone sees. Pass only what should change.",
            parameters: [
                Parameter(
                    name: "do_not_disturb_minutes", kind: .integer,
                    description: "Mutes notifications and shows Do Not Disturb for this many minutes. 0 ends it."),
                .boolean("away", "True shows the person as away; false goes back to automatic."),
                .string("status_text", "A custom status, such as \"In a workshop\". An empty text clears it."),
                .string("status_emoji", "The custom status's emoji. Default 💬."),
                Parameter(
                    name: "status_minutes", kind: .integer,
                    description: "Clear the custom status after this many minutes. Without it, it stays."),
            ], writes: true, run: { try await $0.setStatus($1) }),
    ]
}

extension MCPServer {
    func presence(_ arguments: JSONValue) async throws -> [JSONValue] {
        let ids = (arguments["person_ids"]?.array ?? []).compactMap(\.string).map { PersonID($0) }
        guard !ids.isEmpty else { throw MCPError("Missing `person_ids`.") }
        for id in ids { presences[id] = nil }
        try await backend.fetchPresence(ids)
        // The answers come as events, which the listener notes a moment after the call returns.
        for _ in 0..<20 where !ids.allSatisfy({ presences[$0] != nil }) { try await Task.sleep(for: .milliseconds(50)) }
        return MCPTool.text(
            .array(
                ids.compactMap { id in
                    guard let known = presences[id], let presence = known.presence else { return nil }
                    var json: [String: JSONValue] = ["id": .string(id.rawValue), "presence": .string(presence.title)]
                    json["status"] = known.status.map { .string($0) }
                    return .object(json)
                }))
    }

    func setStatus(_ arguments: JSONValue) async throws -> [JSONValue] {
        var saved: OwnStatus?
        if let minutes = arguments["do_not_disturb_minutes"]?.int {
            saved =
                minutes > 0
                ? try await backend.setDoNotDisturb(for: TimeInterval(minutes * 60)) : try await backend.setAway(false)
        }
        if let away = arguments["away"]?.bool { saved = try await backend.setAway(away) }
        if let text = arguments["status_text"]?.string {
            let expires = arguments["status_minutes"]?.int.map { Date.now.addingTimeInterval(TimeInterval($0 * 60)) }
            saved = try await backend.setCustomStatus(
                text.isEmpty
                    ? nil : CustomStatus(text: text, emoji: arguments["status_emoji"]?.string ?? "💬", expires: expires))
        }
        guard let saved else { throw MCPError("Nothing to change: pass at least one of the status arguments.") }
        var json: [String: JSONValue] = [:]
        switch saved.availability {
        case .automatic: json["availability"] = "automatic"
        case .away: json["availability"] = "away"
        case .doNotDisturb(let until):
            json["availability"] = "do not disturb"
            json["until"] = MCPJSON.time(until)
        }
        if let custom = saved.custom {
            json["status"] = .string("\(custom.emoji) \(custom.text)")
            json["status_until"] = custom.expires.map(MCPJSON.time)
        }
        return MCPTool.text(.object(json))
    }
}
