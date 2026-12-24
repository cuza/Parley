import Foundation
import Testing

@testable import ParleyDomain

/// Only web pages are links the app hands to an opener.
struct WebURLTests {
    @Test func httpAndHTTPSOnly() {
        #expect(URL(string: "https://example.com/a")!.isWebURL)
        #expect(URL(string: "http://example.com/a")!.isWebURL)
        #expect(URL(string: "HTTPS://example.com/a")!.isWebURL)
        #expect(!URL(string: "file:///etc/passwd")!.isWebURL)
        #expect(!URL(string: "smb://server/share")!.isWebURL)
        #expect(!URL(string: "mailto:someone@example.com")!.isWebURL)
    }
}
