import Foundation
import SwiftData

@MainActor
final class PathRepository {
    private let context: ModelContext
    private let calendar: Calendar

    init(context: ModelContext, calendar: Calendar = .current) {
        self.context = context
        self.calendar = calendar
    }

    func enrollment(pathID: String) throws -> PathEnrollment? {
        let all = try context.fetch(FetchDescriptor<PathEnrollment>())
        return all.first { $0.pathID == pathID }
    }

    func activeEnrollment() throws -> PathEnrollment? {
        let all = try context.fetch(FetchDescriptor<PathEnrollment>())
        return all.max { $0.joinedAt < $1.joinedAt }
    }

    func enroll(path: PathDefinition, now: Date = .now) throws -> PathEnrollment {
        if let existing = try enrollment(pathID: path.id) {
            return existing
        }
        let created = PathEnrollment(
            pathID: path.id,
            pathVersion: path.version,
            directionID: path.directionID,
            joinedAt: now
        )
        context.insert(created)
        try context.save()
        return created
    }

    func markBookCompleted(_ bookKey: String, in enrollment: PathEnrollment) throws {
        guard !enrollment.completedBookKeys.contains(bookKey) else { return }
        enrollment.completedBookKeys.append(bookKey)
        try context.save()
    }
}