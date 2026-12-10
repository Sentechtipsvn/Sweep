import SwiftUI

private enum AppRelease {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—" }
}

struct HomeView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var store: DeliveryStore
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: typeSize.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                NavigationLink { ToolkitHealthView() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "square.3.layers.3d").font(.system(size: 28, weight: .medium))
                            .frame(width: 48, height: 48).background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 14))
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Công cụ thông minh").font(.headline)
                            Text("8 tiện ích · Kiểm tra tình trạng").font(.caption)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    }.foregroundStyle(.white).padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .background(ForestTheme.hero, in: RoundedRectangle(cornerRadius: 22))
                }.accessibilityIdentifier("tool.health")
                sectionTitle("Ảnh & tệp", icon: "photo.on.rectangle")
                LazyVGrid(columns: columns, spacing: 10) {
                    NavigationLink { LibraryView(mode: .duplicates) } label: {
                        ToolIcon(title: "Ảnh trùng", detail: "Tìm bản trùng", asset: "tool-duplicates")
                    }.accessibilityIdentifier("tool.duplicates")
                    NavigationLink { LibraryView(mode: .screenshots) } label: {
                        ToolIcon(title: "Ảnh màn hình", detail: "Lọc ảnh chụp", asset: "tool-screenshots")
                    }.accessibilityIdentifier("tool.screenshots")
                    NavigationLink { CompressionView() } label: {
                        ToolIcon(title: "Nén ảnh", detail: "Giảm dung lượng", asset: "tool-compress")
                    }.accessibilityIdentifier("tool.compress")
                    NavigationLink { FilesView() } label: {
                        ToolIcon(title: "Tệp lớn", detail: "Kiểm tra bộ nhớ", asset: "tool-files")
                    }.accessibilityIdentifier("tool.files")
                }
                sectionTitle("Tiện ích công việc", icon: "briefcase")
                LazyVGrid(columns: columns, spacing: 10) {
                    NavigationLink { PlacesView() } label: {
                        ToolIcon(title: "Vị trí", detail: "Lưu điểm giao", asset: "tool-places")
                    }.accessibilityIdentifier("tool.places")
                    NavigationLink { ContactsView() } label: {
                        ToolIcon(title: "Liên hệ", detail: "Khách & đầu mối", asset: "tool-contacts")
                    }.accessibilityIdentifier("tool.contacts")
                    NavigationLink { MaintenanceView() } label: {
                        ToolIcon(title: "Dọn dẹp", detail: "Dữ liệu tạm", asset: "tool-cleanup")
                    }.accessibilityIdentifier("tool.cleanup")
                    NavigationLink { PayrollView() } label: {
                        TimelineView(.periodic(from: .now, by: 60)) { clock in
                            ToolIcon(title: "Chấm công", detail: "Công & lương", asset: "tool-payroll",
                                     badge: AttendanceReminderPolicy.showDot(store.ledger, now: clock.date))
                        }
                    }.accessibilityIdentifier("tool.payroll")
                }
            }.buttonStyle(.plain).padding(16).frame(maxWidth: 720).frame(maxWidth: .infinity)
        }.background(ForestBackdrop()).sendeliNavigationTitle("Công cụ")
    }

    private func sectionTitle(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon).font(.headline).foregroundStyle(ForestTheme.accent)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct ToolIcon: View {
    let title: String
    let detail: String
    let asset: String
    var badge = false

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(asset).resizable().scaledToFit().frame(width: 42, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if badge { Circle().fill(.orange).frame(width: 10, height: 10)
                        .offset(x: 3, y: -3).accessibilityLabel("Chưa chấm công hôm nay") }
                }.accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                .foregroundStyle(ForestTheme.accent).accessibilityHidden(true)
        }.padding(10).frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
            .forestCard().contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityHint(detail)
            .accessibilityValue(badge ? "Chưa chấm công hôm nay" : "")
    }
}

struct SettingsView: View {
    @EnvironmentObject private var delivery: DeliveryStore
    @EnvironmentObject private var attendance: AttendanceReminderManager
    var body: some View {
        List {
            Section("Trợ lý giao hàng") {
                if let group = URL(string: "https://zalo.me/g/secrqi075") {
                    Link(destination: group) { SettingsExternalLabel(title: "Nhóm Giao Hàng", icon: "person.3.fill") }
                }
                NavigationLink { DeliverySettingsView() } label: { Label("Công đơn và QR công ty", systemImage: "qrcode") }
                NavigationLink { RenewalView() } label: { Label("Gia hạn Sendeli", systemImage: "calendar.badge.clock") }
                NavigationLink { SweepShortcutGuide() } label: { Label("Nhận ảnh bằng Phím tắt", systemImage: "square.and.arrow.down") }
                NavigationLink { DeliveryBackupView() } label: { Label("Sao lưu và khôi phục", systemImage: "externaldrive") }
            }
            Section("Nhắc chấm công") {
                Toggle(isOn: Binding(get: { attendance.enabled }, set: { value in Task { await attendance.setEnabled(value, ledger: delivery.ledger) } })) {
                    Label("Nhắc lúc 08:00", systemImage: "alarm")
                }
                NavigationLink { WorkHolidaySettings() } label: { Label("Lịch nghỉ lễ công ty", systemImage: "calendar") }
                NavigationLink {
                    Form {
                        Section { Text(attendance.status) }
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                            Link("Mở cài đặt thông báo của iOS", destination: url)
                        }
                    }.sendeliNavigationTitle("Cài đặt thông báo")
                } label: { Label("Cài đặt thông báo", systemImage: "bell.badge") }
            }
            Section("Quyền riêng tư") {
                NavigationLink { PhotoAccessSettings() } label: { Label("Quyền truy cập", systemImage: "hand.raised") }
                NavigationLink { DataProtectionSettings() } label: { Label("Bảo vệ dữ liệu", systemImage: "lock.shield") }
            }
            Section("Giới thiệu") {
                LabeledContent { Text("\(AppRelease.version) (\(AppRelease.build)) · thử nghiệm") } label: { Label("Phiên bản", systemImage: "info.circle") }
                LabeledContent { Text("© Sentechtipsvn") } label: { Label("Phát triển", systemImage: "hammer") }
            }
        }.listStyle(.insetGrouped).buttonStyle(.automatic).sendeliNavigationTitle("Cài đặt")
    }
}

private struct SettingsExternalLabel: View {
    let title: String
    let icon: String
    var body: some View {
        HStack {
            Label { Text(title).foregroundStyle(.primary) } icon: { Image(systemName: icon) }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
        }.frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
    }
}

private struct PhotoAccessSettings: View {
    @EnvironmentObject private var library: PhotoStore
    @AppStorage("photoLimit") private var photoLimit = 500
    @AppStorage("allowCloudScan") private var allowCloud = false
    var body: some View {
        Form {
            Section("Quyền truy cập") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    Link("Mở cài đặt quyền của Sendeli", destination: url)
                }
                Text("Quyền ảnh giới hạn chỉ cho Sendeli xem các ảnh Sếp đã chọn. App không thể dọn cache của các ứng dụng khác hoặc toàn bộ Dữ liệu hệ thống.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Quét thư viện ảnh") {
                Stepper("\(photoLimit) ảnh gần nhất", value: $photoLimit, in: 100...5000, step: 100).disabled(library.busy)
                Toggle("Cho tải ảnh gốc từ iCloud khi quét", isOn: $allowCloud).disabled(library.busy)
                Text("Bật để tải ảnh gốc còn trên iCloud khi đối chiếu. Thao tác này có thể dùng mạng và tăng dung lượng tạm.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.sendeliNavigationTitle("Quyền truy cập").buttonStyle(.automatic)
            .onChange(of: photoLimit) { _, _ in if library.canRead { library.reload() } }
    }
}

private struct DataProtectionSettings: View {
    @AppStorage(OriginalPhotoPolicy.key) private var policy = OriginalPhotoPolicy.ask.rawValue
    var body: some View {
        Form {
            Section("Ảnh gốc sau khi gửi Zalo") {
                Picker("Ảnh trong thư viện", selection: Binding(get: {
                    policy == OriginalPhotoPolicy.keep.rawValue ? OriginalPhotoPolicy.keep : .ask
                }, set: { policy = $0.rawValue })) {
                    Text(OriginalPhotoPolicy.ask.rawValue).tag(OriginalPhotoPolicy.ask)
                    Text(OriginalPhotoPolicy.keep.rawValue).tag(OriginalPhotoPolicy.keep)
                }
                Text("Chỉ xóa ảnh sau khi Sếp xác nhận. Xóa trong iCloud Photos sẽ đồng bộ sang thiết bị khác. Ảnh vào Đã xóa gần đây, dung lượng trống có thể chưa tăng ngay.")
            }
            Section("Sổ và ảnh chứng từ") {
                Text("Sổ lưu trên thiết bị. Xóa ứng dụng có thể xóa sổ. Xuất bản sao ra Tệp trước khi đổi máy hoặc cài lại.")
                Text("Sendeli tạo bản JPEG riêng khi chia sẻ và giữ ảnh đã nhập. Bản sao lưu có thể chứa ảnh gốc cùng thông tin vị trí trong ảnh. Chỉ lưu hoặc chuyển bản sao đến nơi tin cậy.")
                Text("Sổ giao hàng hoạt động offline sau khi nhập đủ ảnh. Sendeli không gửi ảnh lên máy chủ của Sendeli. Sếp chọn ứng dụng nhận và xác nhận gửi báo cáo.")
            }
        }.sendeliNavigationTitle("Bảo vệ dữ liệu").buttonStyle(.automatic)
    }
}

private struct WorkHolidaySettings: View {
    @EnvironmentObject private var store: DeliveryStore
    private func binding<T>(_ path: WritableKeyPath<WorkHolidayOptions, T>) -> Binding<T> {
        Binding(get: { (store.ledger.settings.holidays ?? WorkHolidayOptions())[keyPath: path] }, set: { newValue in
            store.change { ledger in
                var options = ledger.settings.holidays ?? WorkHolidayOptions()
                options[keyPath: path] = newValue
                ledger.settings.holidays = options
            }
        })
    }
    var body: some View {
        Form {
            Section("Lịch nhắc 08:00") {
                Text("Bỏ qua Chủ nhật, 1/1, 30/4, 1/5, 2/9, Giỗ Tổ 10/3 âm lịch và 5 ngày Tết.")
                Picker("Năm ngày Tết", selection: binding(\.beforeTet)) {
                    ForEach(1...3, id: \.self) { n in Text("\(n) ngày trước, \(5-n) ngày từ mùng 1").tag(n) }
                }
                Picker("Quốc khánh", selection: binding(\.nationalDayOffset)) {
                    Text("Chỉ 2/9").tag(0)
                    Text("1/9 và 2/9").tag(-1)
                    Text("2/9 và 3/9").tag(1)
                }
                Toggle("Nghỉ bù khi lễ trùng Chủ nhật", isOn: binding(\.compensateSunday))
            }
        }.sendeliNavigationTitle("Lịch nghỉ lễ")
    }
}
