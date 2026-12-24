import Foundation

extension URL {
    /// A web page the user can be sent to: http or https only. A URL from a message, a card or Google Contacts can name
    /// any scheme (`file:`, `smb:`, an app's own), so it is checked before it reaches an opener.
    public var isWebURL: Bool {
        switch scheme?.lowercased() {
        case "http", "https": true
        default: false
        }
    }
}
