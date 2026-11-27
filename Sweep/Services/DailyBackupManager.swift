import AppIntents
import BackgroundTasks
import SwiftUI

private struct DailyBackupPreferences: Codable {
    var enabledAt: Date?
    var parts = BackupPart.all
    var folder: Data?
    var folderName = ""
    var lastSlot: Date?
    var lastSuccess: Date?
    var lastFile: String?
}

@MainActor
final class DailyBackupManager: ObservableObject {
    static let shared = DailyBackupManager()
    // AltStore may re-sign the bundle with another identifier; the task ID must match Info.plist.
    static var identifier: String {
        let ids = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]
        return ids?.first ?? "com.sentechtipsvn.sweep.dailybackup"
    }
    private static let key = "sendeli.dailyBackup.v1"
    @Published private var prefs: DailyBackupPreferences {
        didSet {
            if let data = try? JSONEncoder().encode(prefs) { UserDefaults.standard.set(data, forKey: Self.key) }
        }
    }
    @Published private(set) var running = false
    @Published private(set) var issue: String {
        didSet { UserDefaults.standard.set(issue, forKey: "sendeli.dailyBackup.issue") }
    }
    var enabled: Bool { prefs.enabledAt != nil }
    var folderName: String { prefs.folderName }
    var parts: Set<BackupPart> { prefs.parts }
    var lastSuccess: Date? { prefs.lastSuccess }
    var lastFile: String? { prefs.lastFile }

    private init() {
        prefs = UserDefaults.standard.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode(DailyBackupPreferences.self, from: $0)
        } ?? DailyBackupPreferences()
        issue = UserDefaults.standard.string(forKey: "sendeli.dailyBackup.issue") ?? ""
    }

    func choose(_ url: URL) throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        prefs.folder = bookmark
        prefs.folderName = url.lastPathComponent
        issue = ""
        schedule()
    }

    func setParts(_ selection: Set<BackupPart>) {
        prefs.parts = selection
        if selection.isEmpty { setEnabled(false) }
    }

    func setEnabled(_ value: Bool) {
        guard value != enabled else { return }
        if value {
            guard prefs.folder != nil, !parts.isEmpty else { return }
            prefs.enabledAt = Date()
        } else { prefs.enabledAt = nil }
        issue = ""
        schedule()
    }

    private func due(_ now: Date) -> Date? {
        prefs.enabledAt.flatMap { DailyBackupSchedule.due(at: now, enabledAt: $0, completed: prefs.lastSlot) }
    }

    func schedule() {
        let scheduler = BGTaskScheduler.shared
        guard enabled else {
            scheduler.cancel(taskRequestWithIdentifier: Self.identifier)
            return
        }
        let now = Date()
        let request = BGProcessingTaskRequest(identifier: Self.identifier)
        request.earliestBeginDate = due(now) == nil ? DailyBackupSchedule.next(after: now) : now.addingTimeInterval(60)
        do { try scheduler.submit(request) }
        catch { issue = "iOS chưa nhận lịch chạy nền. Sendeli sẽ chạy bù khi mở ứng dụng. " + error.localizedDescription }
    }

    func runIfDue() async throws {
        guard let slot = due(Date()), !running, let bookmark = prefs.folder else { return }
        running = true
        defer { running = false }
        do {
            var stale = false
            let folder = try URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
            let accessed = folder.startAccessingSecurityScopedResource()
            defer { if accessed { folder.stopAccessingSecurityScopedResource() } }
            if stale {
                prefs.folder = try folder.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            }
            let file = try await DeliveryStore.shared.writeDailyBackup(to: folder, slot: slot, parts: parts)
            var next = prefs
            next.lastSlot = slot
            next.lastSuccess = Date()
            next.lastFile = file.lastPathComponent
            prefs = next
            issue = ""
        } catch {
            issue = "Chưa sao lưu. " + error.localizedDescription
            throw error
        }
    }

    func whileActive() async {
        while enabled && !Task.isCancelled {
            do { try await runIfDue() } catch { }
            guard !Task.isCancelled else { return }
            schedule()
            let now = Date()
            let wait = due(now) == nil ? DailyBackupSchedule.next(after: now).timeIntervalSince(now) : 60
            do { try await Task.sleep(for: .seconds(max(1, wait))) } catch { return }
        }
    }
}

final class BackupAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: DailyBackupManager.identifier, using: .main) { task in
            let job = Task { @MainActor in
                let manager = DailyBackupManager.shared
                do {
                    try Task.checkCancellation()
                    try await manager.runIfDue()
                    manager.schedule()
                    task.setTaskCompleted(success: !Task.isCancelled)
                } catch {
                    manager.schedule()
                    task.setTaskCompleted(success: false)
                }
            }
            task.expirationHandler = { job.cancel() }
        }
        return true
    }
}

struct RunDailyDeliveryBackup: AppIntent {
    static var title: LocalizedStringResource = "Sao lưu Sendeli lúc 18h"
    static var description = IntentDescription("Ghi bản sao đến hạn vào thư mục và theo các mục đã chọn trong Sendeli.")
    static var openAppWhenRun = false

    @MainActor func perform() async throws -> some IntentResult {
        let manager = DailyBackupManager.shared
        guard manager.enabled else { throw DeliveryError.invalid("Bật sao lưu tự động và chọn thư mục trong Cài đặt Sendeli.") }
        try await manager.runIfDue()
        manager.schedule()
        return .result()
    }
}
