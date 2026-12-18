import AppKit
import ParleyData
import ParleyDomain

/// `Parley --mcp`: this process serves Google Chat to an MCP client on stdin and stdout, on the app's saved session,
/// and never opens a window. The app itself may be running beside it or not.
enum MCPLaunch {
    static func run() -> Never {
        let server = MCPServer(backend: backend(), settings: settings) {
            // The app this executable belongs to, as Finder would open it.
            NSWorkspace.shared.open(Bundle.main.bundleURL)
        }
        Task.detached {
            await server.run()
            exit(0)  // the client closed stdin
        }
        dispatchMain()
    }

    /// Google Chat without the push channel: a tool call is a request and its answer. A Debug build's demo workspace
    /// (`-uiTestingDemo`) serves its made-up conversations instead, with nothing sent anywhere.
    private static func backend() -> any ChatBackend {
        #if DEBUG
            if demo { return FakeBackend() }
        #endif
        let backend = DynamiteBackend(
            authorizer: WebSessionAuthorizer(vault: SharedSessionVault()), realtime: false)
        Task { for await _ in backend.events {} }  // nobody listens here: drained so they don't pile up
        return backend
    }
    private static var settings: @Sendable () -> MCPSettings {
        #if DEBUG
            if demo { return { MCPSettings(enabled: true, allowsChanges: true) } }
        #endif
        return { .current }
    }
    #if DEBUG
        private static var demo: Bool { CommandLine.arguments.contains("-uiTestingDemo") }
    #endif
}

/// The app's saved session as the server process uses it: it reads it and keeps its cookies current, as the app does,
/// but never deletes it. When Google ends the session, the app is the one that renews it or asks the person to sign in.
struct SharedSessionVault: SessionVault {
    private let keychain = KeychainSessionVault()
    func read() throws -> Data? { try keychain.read() }
    func write(_ data: Data) throws { try keychain.write(data) }
    func delete() throws {}
}
