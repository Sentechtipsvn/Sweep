import Foundation

enum DailyBackupSchedule {
    static func slot(on day: Date) -> Date {
        DeliveryMonth.calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day)!
    }

    static func due(at now: Date, enabledAt: Date, completed: Date?) -> Date? {
        let calendar = DeliveryMonth.calendar
        let today = slot(on: now)
        let latest = now >= today ? today : calendar.date(byAdding: .day, value: -1, to: today)!
        guard now >= enabledAt, latest >= calendar.startOfDay(for: enabledAt),
              completed.map({ $0 < latest }) ?? true else { return nil }
        return latest
    }

    static func next(after now: Date) -> Date {
        let today = slot(on: now)
        return today > now ? today : DeliveryMonth.calendar.date(byAdding: .day, value: 1, to: today)!
    }
}
