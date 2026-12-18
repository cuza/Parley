import SwiftUI

/// Settings ▸ AI Tools: whether an MCP client may use Google Chat through Parley, how far, and adding Parley to one.
struct AIToolsSettings: View {
    @AppStorage(MCPSettings.enabledKey) private var enabled = false
    @AppStorage(MCPSettings.changesKey) private var allowsChanges = false
    /// The tools an install is running in, and what the last one failed with.
    @State private var running: Set<MCPClient> = []
    @State private var failures: [MCPClient: String] = [:]
    /// The tools whose own configuration already runs this copy of Parley, read when the tab shows.
    @State private var installed: Set<MCPClient> = []
    var body: some View {
        Form {
            Section {
                Toggle("Let AI tools use Google Chat", isOn: $enabled)
                Toggle("Allow sending and changes", isOn: $allowsChanges).disabled(!enabled)
            } footer: {
                SettingsFooter(
                    "An AI tool runs Parley as its MCP server and works as you. It reads your conversations and "
                        + "people. With changes allowed it also sends, edits and deletes your messages, reacts, stars "
                        + "and marks read.")
            }
            Section {
                ForEach(MCPClient.allCases) { client in
                    LabeledContent {
                        HStack {
                            status(of: client)
                            Button(installed.contains(client) ? "Reinstall" : "Install") { install(in: client) }
                                .disabled(running.contains(client))
                        }
                    } label: {
                        HStack(spacing: 10) {
                            icon(of: client)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(client.name)
                                Text(client.maker).font(.callout).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                LabeledContent("Another tool") {
                    Button("Copy Configuration") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(MCPSettings.configuration(), forType: .string)
                    }
                }
            } header: {
                Text("Add Parley to")
            } footer: {
                SettingsFooter(
                    "Install adds this copy of Parley to the tool for every project, with the tool's own command. "
                        + "For another tool, paste the configuration into its MCP settings.")
            }
        }
        .onAppear { installed = Set(MCPClient.allCases.filter { $0.isInstalled() }) }
    }
    /// The tool's logo in a rounded tile, as Xcode's Intelligence settings draw an agent's. The tile keeps its colour
    /// in both appearances, so a dark logo stays readable.
    private func icon(of client: MCPClient) -> some View {
        let tile = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return Image(client.icon).resizable().scaledToFit().padding(3.5).frame(width: 28, height: 28)
            .background(client == .claude ? Color(red: 0.85, green: 0.47, blue: 0.34) : .white, in: tile)
            .overlay(tile.strokeBorder(.black.opacity(0.15), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
    @ViewBuilder private func status(of client: MCPClient) -> some View {
        if running.contains(client) {
            ProgressView().controlSize(.small)
        } else if let failure = failures[client] {
            Text(failure).font(.caption).foregroundStyle(.red).multilineTextAlignment(.trailing)
        } else if installed.contains(client) {
            Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
        }
    }
    private func install(in client: MCPClient) {
        running.insert(client)
        failures[client] = nil
        Task {
            do {
                try await client.install()
                if client.isInstalled() { installed.insert(client) }
            } catch {
                failures[client] = error.localizedDescription
            }
            running.remove(client)
        }
    }
}
