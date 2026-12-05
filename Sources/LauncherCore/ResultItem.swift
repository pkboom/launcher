import Foundation

/// One row in the launcher's result list.
public struct ResultItem: Identifiable, Equatable, Sendable {
    public enum Icon: Equatable, Sendable {
        /// An image file (PNG, ICNS, …).
        case file(String)
        /// The Finder icon of a file or folder.
        case fileIcon(String)
        /// An SF Symbol name.
        case symbol(String)
    }

    public enum Action: Equatable, Sendable {
        /// Replace the query with this text and keep the window open.
        case autocomplete(String)
        /// Open the URL. With `submit`, press Return once the browser's focused text box holds that text.
        case openURL(URL, submit: String? = nil)
        /// Copy text to the clipboard.
        case copy(String)
        /// Continue a workflow from the object `fromUID`, passing `arg` along.
        case runFlow(workflowID: String, fromUID: String, arg: String, variables: [String: String])
        case system(SystemCommand)
        case none
    }

    public var id: String
    public var title: String
    public var subtitle: String
    public var icon: Icon
    public var action: Action
    /// Text that Tab puts into the query.
    public var autocomplete: String?

    public init(
        id: String, title: String, subtitle: String = "", icon: Icon,
        action: Action, autocomplete: String? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.action = action
        self.autocomplete = autocomplete
    }
}
