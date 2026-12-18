import Foundation

/// An AI tool Parley can add itself to as an MCP server, through the tool's own command.
enum MCPClient: String, CaseIterable, Identifiable {
    case claude, codex, antigravity, openCode
    static let server = "google-chat"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        case .openCode: "OpenCode"
        }
    }
    /// Who makes the tool, as its row's second line.
    var maker: String {
        switch self {
        case .claude: "Anthropic"
        case .codex: "OpenAI"
        case .antigravity: "Google"
        case .openCode: "Anomaly"
        }
    }
    /// The tool's logo in the asset catalog.
    var icon: String { "mcp-\(rawValue)" }
    /// The tool's command-line program.
    var tool: String {
        switch self {
        case .claude: "claude"
        case .codex: "codex"
        case .antigravity: "agy"
        case .openCode: "opencode"
        }
    }
    /// The tool's commands that add `executable --mcp` for every project of this user, in order. Only the last one has
    /// to succeed: Claude Code refuses a name it already has, so its entry is removed first, and
    /// Antigravity's too.
    func commands(executable: String) -> [[String]] {
        let server = Self.server
        let run = ["--", executable, MCPSettings.flag]
        switch self {
        case .claude:
            return [["mcp", "remove", "--scope", "user", server], ["mcp", "add", "--scope", "user", server] + run]
        case .codex: return [["mcp", "add", server] + run]
        case .antigravity: return [["mcp", "remove", server], ["mcp", "add", server] + run]
        case .openCode: return [["mcp", "add", "--global", server] + run]
        }
    }
    /// Adds this copy of Parley to the tool, replacing an earlier entry.
    func install(executable: String = Bundle.main.executablePath ?? "") async throws {
        let commands = commands(executable: executable)
        for command in commands.dropLast() { _ = try? await Self.run(tool, command) }
        try await Self.run(tool, commands[commands.count - 1])
    }

    /// The file the tool keeps this user's MCP servers in.
    func configuration(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        switch self {
        case .claude: home.appending(path: ".claude.json")
        case .codex: home.appending(path: ".codex/config.toml")
        case .antigravity: home.appending(path: ".gemini/config/mcp_config.json")
        case .openCode: home.appending(path: ".config/opencode/opencode.json")
        }
    }
    // ponytail: a text search, not a parse of each tool's format. Parse if it ever reports a wrong state.
    /// Whether the tool already runs this copy of Parley: its file names the server and this executable.
    func isInstalled(
        executable: String = Bundle.main.executablePath ?? "",
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        guard let text = try? String(contentsOf: configuration(home: home), encoding: .utf8) else { return false }
        return text.contains(Self.server) && text.contains(executable)
    }

    // ponytail: a PATH set only in .zshrc is not seen. Run an interactive shell if someone's tool isn't found.
    /// Runs a command-line tool and throws what it printed when it fails. A Mac app doesn't get the shell's PATH, so a
    /// login shell finds the tool, helped by the folders these tools install to.
    static func run(_ tool: String, _ arguments: [String]) async throws {
        let process = Process()
        let home = NSHomeDirectory()
        let folders = [
            "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.opencode/bin", "\(home)/.bun/bin",
        ]
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = ([environment["PATH"] ?? "/usr/bin:/bin"] + folders).joined(separator: ":")
        process.environment = environment
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", #"command -v "$1" >/dev/null || exit 127; exec "$@""#, "zsh", tool] + arguments
        let output = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
        guard status != 0 else { return }
        if status == 127 { throw MCPError("Parley couldn't find the `\(tool)` command. Is it installed?") }
        let printed = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        let last = printed.split(whereSeparator: \.isNewline).last.map(String.init)
        throw MCPError(last ?? "`\(tool)` failed with status \(status).")
    }
}
