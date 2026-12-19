import Foundation

enum NoteSource: String, CaseIterable, Sendable {
    case highlight
    case reflection
    case wechat

    var displayName: String {
        switch self {
        case .highlight: "Highlight"
        case .reflection: "Reflection"
        case .wechat: "WeChat"
        }
    }
}