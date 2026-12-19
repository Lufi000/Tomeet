import Foundation
import SwiftData

/// 加入一条路径时钉住版本；之后内容升级也不改这一行。
@Model
final class PathEnrollment {
    @Attribute(.unique) var pathID: String
    var pathVersion: Int
    var directionID: String
    var joinedAt: Date
    var completedBookKeys: [String]

    init(
        pathID: String,
        pathVersion: Int,
        directionID: String,
        joinedAt: Date = .now,
        completedBookKeys: [String] = []
    ) {
        self.pathID = pathID
        self.pathVersion = pathVersion
        self.directionID = directionID
        self.joinedAt = joinedAt
        self.completedBookKeys = completedBookKeys
    }
}