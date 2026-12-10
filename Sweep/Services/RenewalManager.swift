import SwiftUI
import UserNotifications
import CryptoKit
import UniformTypeIdentifiers

struct EmbeddedProfileCheck: Codable, Sendable, Identifiable {
    let role: String
    let expiry: Date?
    let result: String
    var id: String { role }
}

struct RenewalDiagnostics: Codable, Sendable {
    let checkedAt: Date?
    let selectedExpiry: Date?
    let source: SigningExpirySource
    let profiles: [EmbeddedProfileCheck]
    let confirmedAt: Date?
    let remindersEnabled: Bool
    let scheduledCount: Int
    let confirmationInvalidated: Bool
}

private struct ProfileSnapshot: Sendable {
    let profiles: [EmbeddedProfileCheck]
    let fingerprint: String

    static func read(bundleURL: URL) -> ProfileSnapshot {
        var urls = [("Ứng dụng chính", bundleURL)]
        let plugins = bundleURL.appendingPathComponent("PlugIns", isDirectory: true)
        if let items = try? FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil) {
            for item in items.filter({ $0.pathExtension == "appex" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                urls.append(("Extension · " + item.deletingPathExtension().lastPathComponent, item))
            }
        }
        var profiles: [EmbeddedProfileCheck] = []
        var fingerprints: [String] = []
        for (role, bundle) in urls {
            let url = bundle.appendingPathComponent("embedded.mobileprovision")
            var expiry: Date?
            var result = "missing_or_unreadable"
            var fingerprint = result
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0, size <= 4 * 1024 * 1024,
               let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
                fingerprint = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                expiry = SigningExpiry.expiration(in: data)
                result = expiry == nil ? "unsupported_or_invalid" : "embedded_date_read"
            }
            profiles.append(EmbeddedProfileCheck(role: role, expiry: expiry, result: result))
            fingerprints.append(role + ":" + fingerprint)
        }
        return ProfileSnapshot(profiles: profiles, fingerprint: fingerprints.joined(separator: "|"))
    }
}

@MainActor
final class RenewalManager: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published private(set) var expiry: Date?
    @Published private(set) var source = "Chưa có ngày hết hạn"
    @Published private(set) var expirySource: SigningExpirySource = .unknown
    @Published private(set) var status = ""
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "renewal.enabled")
    @Published private(set) var profiles: [EmbeddedProfileCheck] = []
    @Published private(set) var checkedAt: Date?
    @Published private(set) var confirmedAt: Date?
    @Published private(set) var confirmationInvalidated = false
    @Published private(set) var scheduledCount = 0
    @Published private(set) var isChecking = false
    private let manualKey = "renewal.confirmation.v2"
    private var fingerprint: String?
    private var lastLoggedFingerprint: String?
    private var generation = 0
    private var refreshRequested = false
    private let center = UNUserNotificationCenter.current()

    override init() { super.init(); center.delegate = self }

    var diagnostics: RenewalDiagnostics {
        RenewalDiagnostics(checkedAt: checkedAt, selectedExpiry: expiry, source: expirySource,
                           profiles: profiles, confirmedAt: confirmedAt, remindersEnabled: enabled,
                           scheduledCount: scheduledCount, confirmationInvalidated: confirmationInvalidated)
    }

    var legacyExpiry: Date? {
        let value = UserDefaults.standard.double(forKey: "renewal.manualExpiry")
        return value > 0 && value.isFinite ? Date(timeIntervalSince1970: value) : nil
    }

    func setEnabled(_ value: Bool) async {
        if value {
            do {
                guard try await center.requestAuthorization(options: [.alert, .sound, .badge]) else {
                    status = "SIG-003 · iOS chưa cho phép thông báo."
                    SmartDiagnostics.shared.record("SIG-003", stage: "notification_permission"); return
                }
            } catch {
                status = "SIG-003 · Không kiểm tra được quyền thông báo."
                SmartDiagnostics.shared.record("SIG-003", stage: "notification_permission", error: error); return
            }
        }
        enabled = value; UserDefaults.standard.set(value, forKey: "renewal.enabled")
        await refresh()
    }

    func saveManual(_ date: Date) async {
        guard !isChecking, let fingerprint, date.timeIntervalSince1970.isFinite, date > Date() else {
            status = "SIG-004 · Kiểm tra hồ sơ rồi nhập mốc hạn trong tương lai."
            SmartDiagnostics.shared.record("SIG-004", stage: "manual_confirmation")
            return
        }
        let confirmation = SigningConfirmation(expiry: date, confirmedAt: Date(), profileFingerprint: fingerprint)
        do {
            UserDefaults.standard.set(try JSONEncoder().encode(confirmation), forKey: manualKey)
            UserDefaults.standard.removeObject(forKey: "renewal.manualExpiry")
            SmartDiagnostics.shared.record("SIG-010", stage: "user_confirmed_reminder_date")
            await refresh()
        } catch {
            status = "SIG-004 · Không lưu được mốc đã nhập."
            SmartDiagnostics.shared.record("SIG-004", stage: "save_confirmation", error: error)
        }
    }

    func clearManual() async {
        UserDefaults.standard.removeObject(forKey: manualKey)
        UserDefaults.standard.removeObject(forKey: "renewal.manualExpiry")
        await refresh()
    }

    func refresh() async {
        guard !isChecking else { refreshRequested = true; return }
        isChecking = true; defer { isChecking = false }
        repeat {
            refreshRequested = false
            await updateSchedule()
        } while refreshRequested
    }

    private func updateSchedule() async {
        generation += 1; let request = generation
        let url = Bundle.main.bundleURL
        let snapshot = await Task.detached(priority: .utility) { ProfileSnapshot.read(bundleURL: url) }.value
        fingerprint = snapshot.fingerprint
        profiles = snapshot.profiles
        checkedAt = Date()
        let confirmation = UserDefaults.standard.data(forKey: manualKey)
            .flatMap { try? JSONDecoder().decode(SigningConfirmation.self, from: $0) }
        let decision = SigningExpiry.resolve(embedded: profiles.compactMap(\.expiry),
                                             fingerprint: snapshot.fingerprint, confirmation: confirmation)
        expiry = decision.expiry
        expirySource = decision.source
        confirmationInvalidated = decision.confirmationInvalidated
        confirmedAt = decision.source == .userConfirmed ? confirmation?.confirmedAt : nil
        switch decision.source {
        case .embedded: source = "Mốc sớm nhất trong hồ sơ nhúng · chưa xác minh AltStore"
        case .userConfirmed: source = "Mốc nhắc do Sếp xác nhận từ công cụ ký"
        case .unknown: source = "Chưa đọc được mốc hạn"
        }
        if lastLoggedFingerprint != snapshot.fingerprint {
            lastLoggedFingerprint = snapshot.fingerprint
            if profiles.contains(where: { $0.expiry == nil }) {
                SmartDiagnostics.shared.record("SIG-002", stage: "embedded_profile_unavailable")
            }
            if Set(profiles.compactMap(\.expiry)).count > 1 {
                SmartDiagnostics.shared.record("SIG-001", stage: "embedded_profiles_disagree")
            }
        }
        if decision.confirmationInvalidated {
            SmartDiagnostics.shared.record("SIG-005", stage: "profile_changed_reconfirm")
        }

        let pending = await center.pendingNotificationRequests()
        guard request == generation else { return }
        let renewalIDs = pending.filter { $0.identifier.hasPrefix("sweep.renewal.") }.map(\.identifier)
        center.removePendingNotificationRequests(withIdentifiers: renewalIDs)
        let delivered = await center.deliveredNotifications()
        guard request == generation else { return }
        center.removeDeliveredNotifications(withIdentifiers: delivered.filter { $0.request.identifier.hasPrefix("sweep.renewal.") }.map { $0.request.identifier })
        scheduledCount = 0
        guard enabled else { status = "Nhắc gia hạn đang tắt."; return }
        guard let expiry else { status = "SIG-002 · Đối chiếu AltStore và xác nhận mốc nhắc."; return }
        let permission = await center.notificationSettings()
        guard request == generation else { return }
        guard permission.authorizationStatus == .authorized || permission.authorizationStatus == .provisional else {
            status = "SIG-003 · iOS chưa cho phép thông báo."
            SmartDiagnostics.shared.record("SIG-003", stage: "notification_permission")
            return
        }
        let otherCount = pending.count - renewalIDs.count
        let budget = min(48, max(0, 64 - otherCount))
        let dates = SigningExpiry.reminders(expiry: expiry, now: Date(), limit: budget)
        guard !dates.isEmpty else {
            status = "SIG-006 · Hết chỗ đặt lịch thông báo."
            SmartDiagnostics.shared.record("SIG-006", stage: "notification_capacity")
            return
        }
        do {
            for date in dates {
                guard request == generation else { return }
                let content = UNMutableNotificationContent()
                content.title = date < expiry ? "Sendeli sắp đến mốc nhắc hạn ký" : "Kiểm tra gia hạn Sendeli"
                content.body = "Mốc nhắc: \(expiry.formatted(date: .numeric, time: .shortened)). Mở AltStore để đối chiếu."
                content.sound = .default
                content.userInfo = ["route": "renewal"]
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
                let id = "sweep.renewal.\(Int(expiry.timeIntervalSince1970)).\(Int(date.timeIntervalSince1970))"
                try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
                scheduledCount += 1
            }
            status = "Đã yêu cầu đặt \(scheduledCount) nhắc, cách nhau 3 giờ, bắt đầu từ 24 giờ trước mốc hạn."
        } catch {
            status = "SIG-006 · Đã đặt \(scheduledCount)/\(dates.count) nhắc. Kiểm tra lại thông báo."
            SmartDiagnostics.shared.record("SIG-006", stage: "schedule_notifications", error: error)
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.notification.request.content.userInfo["route"] as? String == "renewal" {
            Task { @MainActor in NotificationCenter.default.post(name: .sweepRenewalSelected, object: nil) }
        }
        if response.notification.request.content.userInfo["route"] as? String == "attendance" {
            Task { @MainActor in NotificationCenter.default.post(name: .sendeliAttendanceSelected, object: nil) }
        }
        completionHandler()
    }
}

struct RenewalView: View {
    @EnvironmentObject private var renewal: RenewalManager
    @Environment(\.colorScheme) private var scheme
    @State private var manual = Date().addingTimeInterval(24 * 3600)
    @State private var showManual = false
    @State private var confirmManual = false
    @State private var document: SendeliJSONDocument?
    @State private var showExport = false
    @State private var exportMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TimelineView(.periodic(from: .now, by: 30)) { clock in
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Mốc nhắc gia hạn", systemImage: "calendar.badge.clock").font(.subheadline.weight(.semibold))
                        if let expiry = renewal.expiry {
                            Text(SigningExpiry.remainingText(expiry: expiry, now: clock.date))
                                .font(.system(.largeTitle, design: .rounded).weight(.bold)).monospacedDigit()
                            Text(expiry.formatted(date: .complete, time: .shortened)).font(.subheadline)
                        } else { Text("Chưa xác định").font(.title2.bold()) }
                        Text(renewal.source).font(.footnote)
                    }.foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20).background(ForestTheme.hero, in: RoundedRectangle(cornerRadius: 24))
                }
                if renewal.confirmationInvalidated {
                    Label("Hồ sơ nhúng đã thay đổi. Đối chiếu lại AltStore trước khi xác nhận mốc mới.", systemImage: "exclamationmark.triangle")
                        .font(.subheadline).foregroundStyle(.orange).padding(14).forestCard()
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Hồ sơ ký trong ứng dụng").font(.headline)
                    ForEach(renewal.profiles) { profile in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(profile.role).font(.subheadline.weight(.semibold))
                            if let expiry = profile.expiry {
                                Text(expiry.formatted(date: .numeric, time: .shortened)).font(.subheadline).monospacedDigit()
                            } else { Text("Không đọc được hồ sơ").font(.footnote).foregroundStyle(.orange) }
                        }
                    }
                    Text("AltStore có thể gia hạn trong hệ thống mà không cập nhật hồ sơ nhúng. Sendeli không đọc được hạn ký thực tế của AltStore qua sandbox.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let date = renewal.checkedAt {
                        Text("Đọc gần nhất: " + date.formatted(date: .numeric, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button { Task { await renewal.refresh() } } label: {
                        if renewal.isChecking { ProgressView().frame(maxWidth: .infinity) }
                        else { Label("Kiểm tra lại hạn ký", systemImage: "arrow.clockwise").frame(maxWidth: .infinity) }
                    }.buttonStyle(.bordered).disabled(renewal.isChecking)
                }.padding(16).forestCard()
                VStack(alignment: .leading, spacing: 12) {
                    Text("Đối chiếu công cụ ký").font(.headline)
                    Text("Sau khi Refresh trong AltStore, xác nhận mốc nhắc theo thông tin Sếp kiểm tra. Nếu AltStore chỉ hiện số ngày làm tròn, chọn mốc nhắc sớm an toàn; không coi đó là giờ hết hạn chính xác.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let date = renewal.confirmedAt {
                        Text("Đã xác nhận: " + date.formatted(date: .numeric, time: .shortened)).font(.caption)
                    } else if let date = renewal.legacyExpiry {
                        Text("Mốc nhập trước đây: " + date.formatted(date: .numeric, time: .shortened)).font(.caption)
                    }
                    Button("Xác nhận mốc mới từ AltStore") {
                        if let date = renewal.expiry, date > Date() { manual = date }
                        else { manual = Date().addingTimeInterval(24 * 3600) }
                        showManual = true
                    }.buttonStyle(.borderedProminent).disabled(renewal.isChecking || renewal.checkedAt == nil)
                    if renewal.expirySource == .userConfirmed || renewal.confirmationInvalidated || renewal.legacyExpiry != nil {
                        Button("Bỏ mốc đã nhập", role: .destructive) { Task { await renewal.clearManual() } }
                            .disabled(renewal.isChecking)
                    }
                }.padding(16).forestCard()
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Nhắc gia hạn Sendeli", isOn: Binding(get: { renewal.enabled }, set: { value in Task { await renewal.setEnabled(value) } }))
                    Text(renewal.status).font(.footnote).foregroundStyle(.secondary)
                    Button("Mở cài đặt thông báo") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    Text("Thông báo phụ thuộc quyền iOS và Focus; không bảo đảm phát khi app đã hết hạn.")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(16).forestCard()
                Button {
                    do { document = try SmartDiagnostics.shared.document(renewal: renewal.diagnostics); showExport = true }
                    catch { exportMessage = "Không tạo được nhật ký JSON." }
                } label: { Label("Xuất nhật ký kiểm tra JSON", systemImage: "doc.text").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
            }.padding(16).frame(maxWidth: 680).frame(maxWidth: .infinity)
        }
        .background(ForestBackdrop())
        .sendeliNavigationTitle("Gia hạn Sendeli").navigationBarTitleDisplayMode(.inline)
        .task { await renewal.refresh() }
        .sheet(isPresented: $showManual) {
            NavigationStack {
                Form {
                    Section("Mốc nhắc Sếp đã đối chiếu") {
                        DatePicker("Nhắc trước hạn này", selection: $manual, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                        Text("Mốc nhập tay chỉ phục vụ nhắc nhở, không gia hạn ứng dụng và không xác minh chứng chỉ.")
                            .font(.footnote)
                    }
                    Button("Lưu mốc nhắc") { confirmManual = true }.disabled(manual <= Date() || renewal.isChecking)
                }.navigationTitle("Xác nhận hạn").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Hủy") { showManual = false } } }
                    .confirmationDialog("Sếp đã đối chiếu mốc này trong công cụ ký?", isPresented: $confirmManual, titleVisibility: .visible) {
                        Button("Đã đối chiếu") { Task { await renewal.saveManual(manual); showManual = false } }
                        Button("Hủy", role: .cancel) {}
                    }
            }
        }
        .fileExporter(isPresented: $showExport, document: document, contentType: .json, defaultFilename: "Sendeli-diagnostics") { result in
            if case .failure = result { exportMessage = "Không xuất được nhật ký. Kiểm tra quyền thư mục." }
        }
        .alert("Sendeli", isPresented: Binding(get: { exportMessage != nil }, set: { if !$0 { exportMessage = nil } })) {
            Button("Đóng") { exportMessage = nil }
        } message: { Text(exportMessage ?? "") }
    }
}
