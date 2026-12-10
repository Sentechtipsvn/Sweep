import SwiftUI
import UniformTypeIdentifiers

struct ToolkitHealthView: View {
    @EnvironmentObject private var store: DeliveryStore
    @EnvironmentObject private var library: PhotoStore
    @EnvironmentObject private var renewal: RenewalManager
    @ObservedObject private var backup = DailyBackupManager.shared
    @ObservedObject private var diagnostics = SmartDiagnostics.shared
    @State private var document: SendeliJSONDocument?
    @State private var showExport = false
    @State private var showClear = false
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Tình trạng Sendeli", systemImage: "shield.lefthalf.filled").font(.title2.bold())
                    Text("Dữ liệu đang đọc được · Không tự xóa hoặc sửa hồ sơ.")
                        .font(.subheadline)
                }.padding(18).foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
                    .background(ForestTheme.hero, in: RoundedRectangle(cornerRadius: 22))

                VStack(alignment: .leading, spacing: 14) {
                    Text("Kiểm tra nhanh").font(.headline)
                    LabeledContent("Sổ giao hàng", value: store.blocked ? "Chỉ đọc" : store.busy ? "Đang xử lý" : "Đang mở")
                    LabeledContent("Đơn trong sổ", value: "\(store.ledger.orders.count)")
                    LabeledContent("Ảnh trong hồ sơ", value: "\(store.ledger.allEvidence.count)")
                    Divider()
                    NavigationLink { RenewalView() } label: {
                        HStack {
                            Text("Hạn ký").foregroundStyle(.primary)
                            Spacer()
                            Text(renewal.expirySource == .userConfirmed ? "Đã nhập mốc nhắc" : "Cần đối chiếu")
                                .font(.subheadline).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.caption)
                        }
                    }
                    LabeledContent("Sao lưu tự động", value: backup.enabled ? "Đang bật" : "Đang tắt")
                    if let date = backup.lastSuccess {
                        Text("Lần ghi gần nhất: " + date.formatted(date: .numeric, time: .shortened)).font(.caption)
                    } else { Text("Chưa ghi nhận bản sao tự động thành công.").font(.caption).foregroundStyle(.secondary) }
                    if !backup.issue.isEmpty { Text("Có vấn đề sao lưu. Mở Cài đặt để kiểm tra.").font(.caption).foregroundStyle(.orange) }
                    Divider()
                    LabeledContent("Thư viện ảnh", value: library.canRead ? "\(library.photos.count)/\(library.visibleCount) ảnh đã tải" : "Chưa cấp quyền")
                    LabeledContent("Ảnh trùng", value: library.scanResult.map { "\($0.groups.count) nhóm đã tìm" } ?? "Chưa quét")
                    TimelineView(.periodic(from: .now, by: 60)) { clock in
                        LabeledContent("Chấm công", value: AttendanceReminderPolicy.showDot(store.ledger, now: clock.date) ? "Cần chấm" : "Không có nhắc hiện tại")
                    }
                    Button("Đọc lại mốc hạn ký") { Task { await renewal.refresh() } }
                        .buttonStyle(.bordered).disabled(renewal.isChecking)
                    Text("Đây là trạng thái sổ và kết quả quét gần nhất, không phải chứng nhận toàn bộ dữ liệu đã được kiểm tra hash.")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(16).forestCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text("Nhật ký kỹ thuật").font(.headline)
                    Text("\(diagnostics.events.count) sự kiện · lưu trên thiết bị, tối đa 200 sự kiện. Không lưu tên khách, ảnh, số điện thoại hoặc tệp hồ sơ ký.")
                        .font(.footnote).foregroundStyle(.secondary)
                    ForEach(Array(diagnostics.events.suffix(5).reversed())) { event in
                        HStack {
                            Text(event.code).font(.subheadline.monospaced())
                            Spacer()
                            Text(event.at.formatted(date: .numeric, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Button {
                        do { document = try diagnostics.document(renewal: renewal.diagnostics); showExport = true }
                        catch { message = "Không tạo được nhật ký JSON." }
                    } label: { Label("Xuất nhật ký JSON", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                    Button("Xóa nhật ký kỹ thuật", role: .destructive) { showClear = true }
                        .disabled(diagnostics.events.isEmpty)
                }.padding(16).forestCard()
            }.padding(16).frame(maxWidth: 680).frame(maxWidth: .infinity)
        }.background(ForestBackdrop()).sendeliNavigationTitle("Kiểm tra thông minh")
            .navigationBarTitleDisplayMode(.inline)
            .fileExporter(isPresented: $showExport, document: document, contentType: .json, defaultFilename: "Sendeli-diagnostics") { result in
                if case .failure = result { message = "Không xuất được nhật ký. Kiểm tra quyền thư mục." }
            }
            .confirmationDialog("Xóa nhật ký kỹ thuật trên máy?", isPresented: $showClear, titleVisibility: .visible) {
                Button("Xóa nhật ký", role: .destructive) { diagnostics.clear() }
                Button("Hủy", role: .cancel) {}
            } message: { Text("Không ảnh hưởng đơn hàng, ảnh, công lương hoặc lịch sử giao hàng.") }
            .alert("Sendeli", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("Đóng") { message = nil }
            } message: { Text(message ?? "") }
    }
}
