import SwiftUI

@MainActor
final class DeliveryStore: ObservableObject {
    static let shared = DeliveryStore()
    @Published private(set) var ledger = DeliveryLedger()
    @Published private(set) var busy = false
    @Published private(set) var blocked = false
    @Published private(set) var storageIssue: String?
    @Published var message: String? {
        didSet { if message != nil { successNotice = nil } }
    }
    @Published private(set) var successNotice: DeliverySuccessNotice?
    let root: URL
    let evidenceDirectory: URL
    private var database: DeliveryDatabase?
    private let celebrationHistory: DeliveryCelebrationHistory

    init(root: URL? = nil) {
        var base = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Delivery", isDirectory: true)
        #if DEBUG
        if root == nil, ProcessInfo.processInfo.arguments.contains("--delivery-ui-testing") {
            base = FileManager.default.temporaryDirectory.appendingPathComponent("Sweep-Delivery-UITests", isDirectory: true)
            if ProcessInfo.processInfo.arguments.contains("--reset-delivery") { try? FileManager.default.removeItem(at: base) }
        }
        #endif
        self.root = base; evidenceDirectory = base.appendingPathComponent("Evidence", isDirectory: true)
        celebrationHistory = DeliveryCelebrationHistory(file: base.appendingPathComponent("Presentation-completions.json"))
        do {
            try FileManager.default.createDirectory(at: evidenceDirectory, withIntermediateDirectories: true)
            database = try DeliveryDatabase(url: base.appendingPathComponent("Sweep.sqlite"))
            ledger = try database!.load()
            if ledger.schema == 1 {
                let previous = base
                let recovery = previous.appendingPathComponent("Before-upgrade-0.5-" + UUID().uuidString + ".sweepbackup")
                try DeliveryBackup.write(ledger, evidence: evidenceDirectory, to: recovery, version: 1)
                var upgraded = ledger; upgraded.schema = 2
                for i in upgraded.orders.indices where upgraded.orders[i].settlement != nil && upgraded.orders[i].settlement?.route == nil {
                    let reminder = "Chọn lại nhánh giao phù hợp; các khoản tiền cũ được giữ nguyên."
                    if !upgraded.orders[i].reviewNote.contains(reminder) { upgraded.orders[i].reviewNote += (upgraded.orders[i].reviewNote.isEmpty ? "" : "\n") + reminder }
                }
                upgraded.record("Nâng sổ 0.5", "Giữ nguyên tiền và công; bản trước nâng cấp: " + recovery.lastPathComponent)
                try database!.save(upgraded); ledger = upgraded
            }
            if ledger.schema == 2 {
                let recovery = base.appendingPathComponent("Before-upgrade-0.6-" + UUID().uuidString + ".sweepbackup")
                try DeliveryBackup.write(ledger, evidence: evidenceDirectory, to: recovery, version: 2)
                var upgraded = ledger; upgraded.schema = 3
                upgraded.record("Nâng sổ 0.6", "Giữ công và tiền; bản trước nâng cấp: " + recovery.lastPathComponent)
                try database!.save(upgraded); ledger = upgraded
            }
            for name in ["Backups", "Exports"] {
                try FileManager.default.createDirectory(at: documents.appendingPathComponent(name), withIntermediateDirectories: true)
            }
            celebrationHistory.seed(ledger)
        } catch {
            blocked = true
            storageIssue = "Sổ chưa mở được. Dữ liệu được giữ nguyên. " + error.localizedDescription
            message = storageIssue
        }
    }
    var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    var shareCache: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("DeliveryShares", isDirectory: true) }
    nonisolated static func prepareImages(_ report: DeliveryReport, order: DeliveryOrder, evidence dir: URL, only fileID: UUID? = nil) throws -> [Data] {
        if let fileID, !report.evidenceIDs.contains(fileID) {
            throw DeliveryError.invalid("Ảnh cần gửi lại không còn trong báo cáo.")
        }
        let ids = fileID.map { [$0] } ?? report.evidenceIDs
        let count = ids.count
        try DeliveryReport.validateImageCount(count)
        return try ids.enumerated().map { index, id in
            do {
                guard let file = order.activeEvidence.first(where: { $0.id == id }) else {
                    throw DeliveryError.invalid("Ảnh không còn trong hồ sơ.")
                }
                return try autoreleasepool {
                    try EvidenceFiles.verify(file, directory: dir)
                    return try InvoiceImageEncoder.shareJPEG(dir.appendingPathComponent(file.filename),
                                                           position: index + 1, count: count)
                }
            } catch {
                throw DeliveryError.invalid("Chưa chuẩn bị được ảnh \(index + 1)/\(count). \(error.localizedDescription) Kiểm tra ảnh và thử lại.")
            }
        }
    }

    // Older app versions left temporary report files here for share extensions.
    nonisolated private static func pruneShareBatches(in directory: URL) {
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-7 * 24 * 60 * 60)
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .contentModificationDateKey, .isSymbolicLinkKey]
        guard let batches = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) else { return }
        for batch in batches where UUID(uuidString: batch.lastPathComponent) != nil {
            guard let values = try? batch.resourceValues(forKeys: keys), values.isDirectory == true,
                  values.isSymbolicLink != true, let date = values.contentModificationDate, date < cutoff else { continue }
            try? fm.removeItem(at: batch)
        }
    }
    func order(_ id: UUID) -> DeliveryOrder? { ledger.orders.first { $0.id == id } }
    func url(_ evidence: DeliveryEvidence) -> URL { evidenceDirectory.appendingPathComponent(evidence.filename) }
    @discardableResult func change(_ operation: (inout DeliveryLedger) throws -> Void, success: String? = nil) -> Bool {
        guard !blocked, let database else {
            message = storageIssue ?? "Sổ đang ở chế độ chỉ đọc. Kiểm tra lỗi mở sổ trước khi ghi thay đổi."
            return false
        }
        guard !busy else { message = "Sổ đang xử lý ảnh hoặc sao lưu. Chờ hoàn tất rồi lưu thay đổi."; return false }
        do {
            var next = ledger; try operation(&next)
            try database.save(next); publishSaved(next, text: success); return true
        } catch { message = error.localizedDescription; return false }
    }
    private func publishSaved(_ next: DeliveryLedger, text: String? = nil) {
        var notice = DeliveryFeedbackPolicy.notice(before: ledger, after: next, text: text)
        ledger = next
        if let ids = notice?.completedOrderIDs, !ids.isEmpty {
            notice?.completedOrderIDs = celebrationHistory.claim(ids)
        }
        if let notice { successNotice = notice }
    }
    func announceSuccess(_ text: String) { successNotice = DeliverySuccessNotice(text: text) }
    func create(_ draft: DeliveryOrder, image: URL?, signedAt: Date?, allowRepeatedImage: Bool = false, asset: String? = nil) async -> UUID? {
        guard !busy, !blocked else { return nil }
        if let old = ledger.orders.first(where: { ($0.sourceID != nil && $0.sourceID == draft.sourceID) || DeliveryOrder.normalizedCode($0.code) == DeliveryOrder.normalizedCode(draft.code) }) { return old.id }
        busy = true; defer { busy = false }
        var file: DeliveryEvidence?
        do {
            if let image {
                let directory = evidenceDirectory
                file = try await Task.detached(priority: .userInitiated) { try EvidenceFiles.importImage(image, role: .invoice, directory: directory) }.value
                if !allowRepeatedImage, let file, let duplicate = ledger.orders.first(where: { $0.evidence.contains { $0.role == .invoice && $0.sha256 == file.sha256 } }) {
                    try? FileManager.default.removeItem(at: url(file))
                    message = "Ảnh này đã có trong phiếu \(duplicate.code). Mở hồ sơ cũ để kiểm tra; nếu là một phiếu khác hợp lệ, bật xác nhận dùng lại ảnh."
                    return nil
                }
            }
            var result = draft
            if let file { result.evidence.append(file) }
            var next = ledger
            let id = try next.insert(result)
            if let signedAt { try next.sign(id, at: signedAt) }
            try database!.save(next)
            if let file { ReportOriginals.remember(asset, file: file) }
            publishSaved(next, text: "Đã nhận đơn · " + result.code); return id
        } catch {
            if let file { try? FileManager.default.removeItem(at: url(file)) }
            message = error.localizedDescription; return nil
        }
    }
    func attach(_ image: URL, role: EvidenceRole, to id: UUID?, asset: String? = nil, replacing oldID: UUID? = nil) async {
        guard !busy, !blocked else { return }
        busy = true; defer { busy = false }
        var file: DeliveryEvidence?
        do {
            let directory = evidenceDirectory
            let imported = try await Task.detached(priority: .userInitiated) { try EvidenceFiles.importImage(image, role: role, directory: directory) }.value
            file = imported
            var next = ledger
            if let id {
                guard let i = next.orders.firstIndex(where: { $0.id == id }), next.orders[i].voidReason == nil else { throw DeliveryError.invalid("Hồ sơ không hợp lệ.") }
                if let oldID {
                    guard next.orders[i].activeEvidence.contains(where: { $0.id == oldID && $0.role == role }) else {
                        throw DeliveryError.invalid("Ảnh đã thay đổi. Mở lại chứng từ.")
                    }
                    try next.excludeEvidence(oldID, orderID: id, reason: "Đổi ảnh")
                }
                if next.orders[i].activeEvidence.contains(where: { $0.role == role && $0.sha256 == imported.sha256 }) {
                    if oldID != nil { throw DeliveryError.invalid("Ảnh đã có trong mục này.") }
                    try? FileManager.default.removeItem(at: url(imported)); return
                }
                next.orders[i].evidence.append(imported); next.orders[i].revision += 1
                next.record("Thêm chứng từ", orderID: id, "\(role.rawValue) · \(imported.sha256)")
            } else { next.settings.qr = imported; next.record("Cập nhật QR công ty", imported.sha256) }
            try database!.save(next)
            if id != nil { ReportOriginals.remember(asset, file: imported) }
            publishSaved(next)
        } catch {
            if let file { try? FileManager.default.removeItem(at: url(file)) }; message = error.localizedDescription
        }
    }
    func prepareReport(_ id: UUID, text: String, evidenceIDs: [UUID]? = nil, only fileID: UUID? = nil) async -> (DeliveryReport, [Data])? {
        guard !busy else {
            message = "SHR-001 · Đang xử lý báo cáo. Chờ tác vụ hiện tại kết thúc."
            SmartDiagnostics.shared.record("SHR-001", stage: "report_busy"); return nil
        }
        guard !blocked, let database, let order = order(id) else {
            message = "SHR-002 · Không mở được sổ hoặc đơn hàng. Kiểm tra lại đơn."
            SmartDiagnostics.shared.record("SHR-002", stage: "report_unavailable"); return nil
        }
        busy = true; defer { busy = false }
        var stage = "report_validate"
        do {
            var next = ledger
            let report = try next.prepareReport(id, text: text, evidenceIDs: evidenceIDs)
            stage = "report_prepare_images"
            let directory = evidenceDirectory
            let images = try await Task.detached(priority: .userInitiated) {
                try Self.prepareImages(report, order: order, evidence: directory, only: fileID)
            }.value
            stage = "report_save"
            try database.save(next)
            ledger = next
            return (report, images)
        } catch {
            let code = stage == "report_validate" ? "SHR-003" : stage == "report_prepare_images" ? "SHR-004" : "SHR-005"
            message = code + " · " + error.localizedDescription
            SmartDiagnostics.shared.record(code, stage: stage, error: error)
            return nil
        }
    }
    func exportBackup(parts: Set<BackupPart> = BackupPart.all) async -> URL? {
        guard !busy, !blocked else { return nil }
        busy = true; defer { busy = false }
        let snapshot = ledger, directory = evidenceDirectory
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("Sweep-\(UUID().uuidString.prefix(8)).sweepbackup")
        do {
            try await Task.detached(priority: .utility) { try DeliveryBackup.write(snapshot, evidence: directory, to: destination, parts: parts) }.value
            announceSuccess("Đã tạo bản sao lưu sổ")
            return destination
        } catch { message = error.localizedDescription; return nil }
    }
    func restore(_ prepared: DeliveryBackup.Prepared, parts: Set<BackupPart> = BackupPart.all) async -> Bool {
        guard !busy, !blocked else { return false }
        busy = true; defer { busy = false }
        var installed: [URL] = []
        do {
            guard parts.isSubset(of: prepared.parts) else { throw DeliveryError.invalid("Bản sao thiếu mục đã chọn.") }
            let previous = ledger, directory = evidenceDirectory
            var next = try previous.restoring(prepared.ledger, parts: parts)
            let recovery = root.appendingPathComponent("Before-restore-\(UUID().uuidString).sweepbackup")
            installed = try await Task.detached(priority: .utility) {
                try DeliveryBackup.write(previous, evidence: directory, to: recovery)
                guard parts.contains(.photos) else { return [URL]() }
                var added: [URL] = []
                do {
                    for file in prepared.ledger.allEvidence {
                        let target = directory.appendingPathComponent(file.filename)
                        if FileManager.default.fileExists(atPath: target.path) { try EvidenceFiles.verify(file, directory: directory) }
                        else {
                            try FileManager.default.copyItem(at: prepared.staging.appendingPathComponent(file.filename), to: target)
                            added.append(target)
                        }
                    }
                    return added
                } catch {
                    for url in added { try? FileManager.default.removeItem(at: url) }
                    throw error
                }
            }.value
            next.schema = 3
            next.record("Khôi phục sổ", "Bản trước khi khôi phục: \(recovery.lastPathComponent)")
            try database!.save(next, replacing: true); ledger = next
            celebrationHistory.seed(next)
            announceSuccess("Đã khôi phục sổ giao hàng")
            return true
        } catch {
            for url in installed { try? FileManager.default.removeItem(at: url) }
            message = error.localizedDescription; return false
        }
    }
}

extension DeliveryStore {
    func maintain(backupFolder: URL, reset: Bool) async -> URL? {
        guard !busy, !blocked, let database else { return nil }
        busy = true; defer { busy = false }
        let access = backupFolder.startAccessingSecurityScopedResource()
        defer { if access { backupFolder.stopAccessingSecurityScopedResource() } }
        do {
            let folder = backupFolder.resolvingSymlinksInPath().standardizedFileURL.path
            let protected = documents.resolvingSymlinksInPath().standardizedFileURL.path
            guard folder != protected, !folder.hasPrefix(protected + "/"), !folder.hasPrefix(root.path) else { throw DeliveryError.invalid("Chọn iCloud Drive hoặc thư mục ngoài Sendeli để giữ bản sao.") }
            let snapshot = ledger, dir = evidenceDirectory
            let pendingScan = try (reset ? SharedInvoiceInbox.appScan() : nil)
            guard pendingScan?.warnings.isEmpty != false else { throw DeliveryError.invalid("Có ảnh chờ lỗi cần kiểm tra trước khi sao lưu và đặt lại.") }
            let pending = pendingScan?.items ?? []
            let destination = backupFolder.appendingPathComponent("Sweep-before-\(reset ? "reset" : "cleanup")-\(UUID().uuidString.prefix(8)).sweepbackup")
            let verified = try await Task.detached(priority: .utility) {
                let staging = FileManager.default.temporaryDirectory.appendingPathComponent("Backup-check-" + UUID().uuidString)
                try DeliveryBackup.write(snapshot, evidence: dir, to: destination)
                let checked = try DeliveryBackup.prepare(destination, staging: staging)
                guard checked.ledger == snapshot else { throw DeliveryError.invalid("Bản sao chưa khớp sổ. Chưa xoá dữ liệu.") }
                if !pending.isEmpty {
                    let extra = destination.deletingPathExtension().appendingPathExtension("pending")
                    try FileManager.default.createDirectory(at: extra, withIntermediateDirectories: true)
                    for item in pending {
                        try EvidenceFiles.verify(item.evidence, directory: item.directory)
                        let target = extra.appendingPathComponent(item.id.uuidString)
                        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
                        for source in [item.image, item.directory.appendingPathComponent("manifest.json")] {
                            try FileManager.default.copyItem(at: source, to: target.appendingPathComponent(source.lastPathComponent))
                        }
                        try EvidenceFiles.verify(item.evidence, directory: target)
                    }
                    let scan = try SharedInvoiceInbox(directory: extra).scan()
                    guard scan.items.count == pending.count, scan.warnings.isEmpty else { throw DeliveryError.invalid("Ảnh chờ chưa sao lưu đủ. Chưa xoá.") }
                }
                return checked
            }.value
            // Never delete the live store if anything changed while the backup was checked.
            guard ledger == snapshot else { throw DeliveryError.invalid("Sổ đã đổi; tạo lại bản sao trước khi dọn.") }
            if reset {
                try database.reset(using: verified); ledger = DeliveryLedger()
                for file in try FileManager.default.contentsOfDirectory(at: evidenceDirectory, includingPropertiesForKeys: nil) { try FileManager.default.removeItem(at: file) }
                for name in ["Backups", "Exports"] {
                    let path = documents.appendingPathComponent(name)
                    for file in try FileManager.default.contentsOfDirectory(at: path, includingPropertiesForKeys: nil) { try FileManager.default.removeItem(at: file) }
                }
                for file in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) where file.pathExtension == "sweepbackup" { try FileManager.default.removeItem(at: file) }
                for item in pending { try SharedInvoiceInbox.removeFromApp(item) }
                for key in ["photoLimit", "allowCloudScan"] { UserDefaults.standard.removeObject(forKey: key) }
            }
            let fm = FileManager.default
            Self.pruneShareBatches(in: shareCache)
            // Specific owned caches only. Do not remove system caches or live files from another tool.
            let cache = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            for name in ["VietQR", "SweepCompression"] {
                let path = cache.appendingPathComponent(name)
                if fm.fileExists(atPath: path.path) { try fm.removeItem(at: path) }
            }
            announceSuccess(reset ? "Đã sao lưu và đặt lại sổ" : "Đã sao lưu và dọn dữ liệu tạm")
            return destination
        } catch { message = "Chưa hoàn tất: " + error.localizedDescription; return nil }
    }
}

extension DeliveryStore {
    func writeDailyBackup(to folder: URL, slot: Date, parts: Set<BackupPart>) async throws -> URL {
        guard !blocked, !busy else { throw DeliveryError.invalid("Sổ đang bận hoặc chưa mở được.") }
        busy = true
        defer { busy = false }
        let snapshot = ledger
        let directory = evidenceDirectory
        let date = DeliveryMonth.calendar.dateComponents([.year, .month, .day], from: slot)
        let filename = String(format: "Sendeli-%04d-%02d-%02d-18h-", date.year!, date.month!, date.day!) + UUID().uuidString.prefix(8) + ".sweepbackup"
        let job = Task.detached(priority: .utility) {
            let fm = FileManager.default
            let temporary = fm.temporaryDirectory.appendingPathComponent("Daily-" + UUID().uuidString)
            defer { try? fm.removeItem(at: temporary) }
            try Task.checkCancellation()
            try DeliveryBackup.write(snapshot, evidence: directory, to: temporary, parts: parts)
            let destination = folder.appendingPathComponent(filename)
            var coordinationError: NSError?
            var writeError: Error?
            NSFileCoordinator().coordinate(writingItemAt: destination, options: [], error: &coordinationError) { target in
                // Publish only a complete archive, even for a file provider on another volume.
                let partial = target.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString + ".partial")
                defer { try? fm.removeItem(at: partial) }
                do {
                    try Task.checkCancellation()
                    try fm.copyItem(at: temporary, to: partial)
                    try Task.checkCancellation()
                    try fm.moveItem(at: partial, to: target)
                } catch { writeError = error }
            }
            if let error = coordinationError as Error? ?? writeError { throw error }
            return destination
        }
        return try await withTaskCancellationHandler(operation: { try await job.value }, onCancel: { job.cancel() })
    }
}
