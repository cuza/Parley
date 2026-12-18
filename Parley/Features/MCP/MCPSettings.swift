import Foundation

/// What Settings ▸ AI Tools allows an MCP client. Both are off until the person turns them on.
struct MCPSettings: Sendable, Equatable {
    /// The server offers its tools at all.
    var enabled = false
    /// The tools that send or change something are offered too.
    var allowsChanges = false

    static let enabledKey = "mcpEnabled", changesKey = "mcpAllowsChanges"
    /// Read on every request: the server is another process, and a change in Settings reaches it without a restart.
    static var current: MCPSettings {
        let defaults = UserDefaults.standard
        return MCPSettings(
            enabled: defaults.bool(forKey: enabledKey), allowsChanges: defaults.bool(forKey: changesKey))
    }

    /// The flag that starts the app as a server instead of opening its windows.
    static let flag = "--mcp"
    /// The entry an MCP client's configuration needs to run this copy of the app as its server.
    static func configuration(executable: String = Bundle.main.executablePath ?? "Parley") -> String {
        let entry: JSONValue = [
            "mcpServers": ["google-chat": ["command": .string(executable), "args": [.string(flag)]]]
        ]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(entry)) ?? Data(), as: UTF8.self)
    }
}
