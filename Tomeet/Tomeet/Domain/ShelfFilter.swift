import Foundation

/// 书架的两层：公版书（目录里有 catalogID）与用户导入。
/// `Book` 的字段在 View 层取出后传进来，Domain 不 import SwiftData。
enum ShelfFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case publicDomain
    case uploads

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .all:          return String(localized: "All")
        case .publicDomain: return String(localized: "Public Domain")
        case .uploads:      return String(localized: "My Books")
        }
    }

    static func shelf(catalogID: String?, sourceFileName: String?) -> ShelfFilter {
        if catalogID != nil { return .publicDomain }
        if sourceFileName != nil { return .uploads }
        return .all
    }

    func admits(catalogID: String?, sourceFileName: String?) -> Bool {
        switch self {
        case .all:          return true
        case .publicDomain: return catalogID != nil
        case .uploads:      return catalogID == nil && sourceFileName != nil
        }
    }
}