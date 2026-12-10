import SwiftUI
import QuickLook
import Photos

struct OrderDetailView: View {
    let id: UUID
    @EnvironmentObject private var store: DeliveryStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var preview: URL?
    @State private var settle = false
    @State private var method: DeliveryMethod?
    @State private var pendingMethod: DeliveryMethod?
    @State private var saveLocation = false
    @State private var locationPrompt = false
    @State private var sign = false
    @State private var edit = false
    @State private var void = false
    @State private var bank = false
    @State private var reason = ""
    private var order: DeliveryOrder? { store.order(id) }
    var body: some View {
        Group {
            if let order {
                VStack(spacing: 0) {
                    if store.busy { ProgressView("Đang xử lý chứng từ…").padding() }
                    SweepGroupedScroll {
                        if store.blocked {
                            SweepCard {
                                Label("Sổ đang ở chế độ chỉ đọc", systemImage: "lock.fill").foregroundStyle(.orange)
                                Button("Xem lỗi mở sổ") { store.message = store.storageIssue }
                            }
                        }
                        SweepCard {
                            if let invoice = order.activeEvidence.first(where: { $0.role == .invoice }) {
                                OrderPhoto(order: order, file: invoice, height: 230)
                                    .overlay(alignment: .topTrailing) {
                                        Menu {
                                            let matches = (store.ledger.contacts ?? []).filter { $0.matches(order.salesperson ?? "") }
                                            if matches.count == 1, let contact = matches.first {
                                                if let u = phoneURL(contact.phone) { Link("Gọi \(contact.name)", destination: u) }
                                                if let u = ContactLinks.zalo(contact.zalo) ?? ContactLinks.zaloPhoneCandidate(contact.phone) { Link("Zalo \(contact.name)", destination: u) }
                                            } else {
                                                NavigationLink("Chọn liên hệ bán hàng") { ContactsView(seller: order.salesperson ?? "") }
                                                NavigationLink("Thêm liên hệ bán hàng") { ContactEditor(initialName: order.salesperson ?? "", role: "Bán hàng") }
                                            }
                                        } label: { Image(systemName: "ellipsis.circle.fill").font(.title).symbolRenderingMode(.palette).foregroundStyle(.blue, .white).padding(8) }.buttonStyle(.borderless).accessibilityLabel("Liên hệ bán hàng")
                                    }
                            }
                            HStack { Text(order.displayCustomer).font(.subheadline.weight(.semibold)); Spacer(); Text(VND.format(order.total)).font(.headline).monospacedDigit() }
                            Text(order.code).font(.caption).foregroundStyle(.secondary)
                            SweepOrderStatus(order: order).font(.subheadline)
                            if !order.address.isEmpty {
                                Text(order.address).textSelection(.enabled)
                                Button { openDirections(order.address) } label: { Label("Chỉ đường", systemImage: "location") }.buttonStyle(SweepPill()).accessibilityIdentifier("order.directions")
                            }
                            if let u = phoneURL(order.phone) { Link(destination: u) { Label(order.phone, systemImage: "phone.fill").frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(SweepPill()) }
                            NavigationLink { OrderQRView(id: id) } label: { Label("QR chuyển khoản", systemImage: "qrcode") }.accessibilityIdentifier("order.qr")
                        }
                        if order.voidReason == nil {
                            SweepCard {
                                ForEach([DeliveryMethod.cash, .bank, .freight]) { item in
                                    Button(item.rawValue) { beginDelivery(item) }.buttonStyle(SweepPill()).accessibilityIdentifier("method.\(item.id)")
                                }
                                if order.activeAssignments.isEmpty {
                                    Text("Chọn cách giao để xác nhận ký nhận trước khi tiếp tục.")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                        SweepCard(title: "Ký nhận và công đơn") {
                            if let assignment = order.assignments.first {
                                LabeledContent(order.activeAssignments.isEmpty ? "Đã điều chỉnh hủy công" : "Công đã ghi nhận", value: VND.format(assignment.fee))
                                LabeledContent("Ngày Sếp ký nhận", value: assignment.signedAt.formatted(date: .numeric, time: .shortened))
                            } else {
                                Text("Chưa xác nhận ký nhận · chưa tính công").foregroundStyle(.secondary)
                                Button("Xác nhận Sếp đã ký nhận phiếu") { sign = true }.accessibilityIdentifier("order.sign")
                            }
                        }
                        SweepCard(title: "Giao và tiền") {
                            LabeledContent("Kết quả", value: order.outcome.rawValue)
                            LabeledContent("Tiền mặt đã thu", value: VND.format(order.cash))
                            LabeledContent("CK khách báo", value: VND.format(order.bank))

                            LabeledContent("Còn lại theo ghi nhận", value: VND.format(order.remaining)).foregroundStyle(order.remaining > 0 ? .orange : .primary)
                            if let value = order.settlement {
                                Text(value.at.formatted(date: .numeric, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                                if !value.note.isEmpty { Text(value.note).font(.footnote) }
                            }

                        }
                        ForEach([EvidenceRole.invoice, .signature, .transfer, .freightSignature, .goods].filter { role in role == .invoice || order.allowedReportRoles.contains(role) || order.activeEvidence.contains(where: { $0.role == role }) }, id: \.self) { role in
                            SweepCard(title: role.rawValue) {
                                let files = order.activeEvidence.filter { $0.role == role }
                                if !files.isEmpty {
                                    ScrollView(.horizontal) {
                                        HStack {
                                            ForEach(files) { file in
                                                OrderPhoto(order: order, file: file, height: 100).frame(width: 100)
                                                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
                                            }
                                        }.animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: files.map(\.id))
                                    }
                                }
                                if order.voidReason == nil { EvidencePicker(title: "Bổ sung \(role.rawValue.lowercased())") { url, asset in await store.attach(url, role: role, to: id, asset: asset) } }
                            }
                        }
                        if order.requiresReport { SweepCard(title: "Chia sẻ") {
                            Label(order.reportSent ? "Đã gửi" : "Chưa gửi", systemImage: order.reportSent ? "checkmark.circle.fill" : "paperplane")
                                .foregroundStyle(order.reportSent ? .green : .secondary)
                            NavigationLink { OrderReportView(id: id) } label: { Label("Chia sẻ đơn", systemImage: "square.and.arrow.up") }.accessibilityIdentifier("order.report")
                        }
                        }
                        if !order.reviewNote.isEmpty {
                            SweepCard(title: "Dữ liệu cũ cần rà soát") {
                                Text(order.reviewNote).font(.footnote).textSelection(.enabled)
                                Button("Đánh dấu đã rà soát dữ liệu cũ") {
                                    _ = store.change { ledger in
                                        guard let i = ledger.orders.firstIndex(where: { $0.id == id }) else { return }
                                        let previous = ledger.orders[i].reviewNote
                                        ledger.orders[i].reviewNote = ""
                                        ledger.record("Sếp xác nhận đã rà soát sổ cũ", orderID: id, previous)
                                    }
                                }
                            }
                        }
                        if !order.deliveryNoteForDisplay.isEmpty { SweepCard(title: "Ghi chú giao hàng") { Text(order.deliveryNoteForDisplay) } }
                        SweepCard {
                            if !order.exclusions.isEmpty {
                                NavigationLink("Ảnh gốc đã loại khỏi báo cáo (\(order.exclusions.count))") {
                                    List(order.evidence.filter { file in order.exclusions.contains { $0.evidenceID == file.id } }) { file in
                                        Button { preview = store.url(file) } label: {
                                            VStack(alignment: .leading) {
                                                EvidenceThumbnail(url: store.url(file), height: 180)
                                                Text(order.exclusions.first(where: { $0.evidenceID == file.id })?.reason ?? "").font(.caption)
                                            }
                                        }.buttonStyle(.plain)
                                    }.sendeliNavigationTitle("Ảnh lưu trong lịch sử").quickLookPreview($preview)
                                }
                            }
                            NavigationLink("Lịch sử hồ sơ") { OrderHistoryView(id: id) }
                            if order.voidReason == nil { Button("Điều chỉnh giao / tiền…") { settle = true }.accessibilityIdentifier("order.settle") }
                            if order.voidReason == nil { Button("Hủy hồ sơ nhập nhầm…", role: .destructive) { reason = ""; void = true } }
                            else { Text("Đã hủy: \(order.voidReason ?? "")").foregroundStyle(.secondary) }
                        }
                    }.accessibilityIdentifier("order.content")
                }
                .sheet(isPresented: $saveLocation) { NavigationStack { PlaceEditor(order: order) } }
                .onAppear { promptForLocation() }
                .alert("Lưu vị trí giao hàng?", isPresented: $locationPrompt) {
                    Button("Lưu vị trí") { markLocationPrompt(); saveLocation = true }
                    Button("Để sau", role: .cancel) { markLocationPrompt() }
                }

                .sheet(isPresented: $settle) { SettlementView(order: order) }
                .sheet(isPresented: $edit) { EditOrderView(order: order) }
                .alert("Hủy và điều chỉnh công?", isPresented: $void) {
                    TextField("Lý do nhập nhầm", text: $reason)
                    Button("Hủy hồ sơ", role: .destructive) { _ = store.change { try $0.void(id, reason: reason) } }
                    Button("Giữ hồ sơ", role: .cancel) {}
                } message: { Text("Giữ lịch sử và chứng từ; điều chỉnh công đã ghi. Hồ sơ có khoản thu phải được rà soát tiền trước.") }
            } else { ContentUnavailableView("Không tìm thấy hồ sơ", systemImage: "doc.questionmark") }
        }
        .sendeliNavigationTitle("Chi tiết đơn").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $method, onDismiss: promptForLocation) { DeliveryFlowView(id: id, method: $0) }
        .sheet(isPresented: $sign, onDismiss: resumeDeliveryAfterSigning) { SignAssignmentView(id: id) }
        .toolbar { if order?.voidReason == nil { Button("Sửa") { edit = true } } }
        .quickLookPreview($preview)
    }
    private func promptForLocation() {
        guard method == nil, !sign, let order, order.taskComplete, order.locationPromptedAt == nil, !store.ledger.hasPlace(for: order) else { return }
        locationPrompt = true
    }
    private func beginDelivery(_ selected: DeliveryMethod) {
        guard !store.busy else { store.message = "Đang xử lý chứng từ. Chờ hoàn tất rồi chọn cách giao."; return }
        guard let order else { return }
        if !order.activeAssignments.isEmpty { method = selected; return }
        guard order.assignments.isEmpty else {
            store.message = "Công đơn này đã được điều chỉnh hủy. Kiểm tra lịch sử hồ sơ trước khi giao tiếp."
            return
        }
        pendingMethod = selected
        sign = true
    }
    private func resumeDeliveryAfterSigning() {
        let selected = pendingMethod
        pendingMethod = nil
        if order?.activeAssignments.isEmpty == false { method = selected }
    }
    private func markLocationPrompt() {
        _ = store.change { ledger in
            if let i = ledger.orders.firstIndex(where: { $0.id == id }) { ledger.orders[i].locationPromptedAt = Date() }
        }
    }
    private func phoneURL(_ text: String) -> URL? {
        let number = text.filter { $0.isNumber || $0 == "+" }
        guard number.filter(\.isNumber).count >= 8 else { return nil }
        return URL(string: "tel:\(number)")
    }
    private func openDirections(_ address: String) {
        let saved = order.flatMap { o in
            (store.ledger.places ?? []).first {
                if o.settlement?.route == .freight { return $0.id == o.freightPlaceID }
                return $0.key == DeliveryPlace.key(customer: o.customer, address: o.address, kind: "Khách hàng", phone: o.phone)
            }
        }
        openPlaceDirections(saved?.destination ?? address)
    }
}

private struct SignAssignmentView: View {
    let id: UUID
    @EnvironmentObject private var store: DeliveryStore
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    @State private var confirmed = false
    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Ngày Sếp ký nhận", selection: $date, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                Button { confirmed.toggle() } label: {
                    Label("Sếp đã ký phiếu nhận việc đi giao", systemImage: confirmed ? "checkmark.square.fill" : "square")
                        .foregroundStyle(confirmed ? Color.green : Color.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("sign.confirm")
                    .accessibilityValue(confirmed ? "Đã xác nhận" : "Chưa xác nhận")
                Text("Ghi công \(VND.format(store.ledger.settings.fee)) đúng một lần. Giao thất bại, chưa thu hoặc CK sau vẫn giữ công. Nhập đơn cũ: chọn đúng ngày ký, không dùng ngày nhập ảnh.").font(.footnote).foregroundStyle(.secondary)
                Button("Ghi công ký nhận") { if store.change({ try $0.sign(id, at: date) }) { dismiss() } }.disabled(!confirmed).accessibilityIdentifier("sign.save")
            }.sendeliNavigationTitle("Xác nhận ký nhận").navigationBarTitleDisplayMode(.inline).toolbar { CloseSheet { dismiss() } }
        }
    }
}

private struct EditOrderView: View {
    let order: DeliveryOrder
    @EnvironmentObject private var store: DeliveryStore
    @Environment(\.dismiss) private var dismiss
    @State private var code: String
    @State private var name: String
    @State private var total: String
    @State private var phone: String
    @State private var address: String
    @State private var note: String
    init(order: DeliveryOrder) {
        self.order = order
        _code = State(initialValue: order.code); _name = State(initialValue: order.customer); _total = State(initialValue: String(order.total))
        _phone = State(initialValue: order.phone); _address = State(initialValue: order.address); _note = State(initialValue: order.deliveryNoteForDisplay)
    }
    var body: some View {
        NavigationStack {
            Form {
                TextField("Mã phiếu", text: $code); TextField("Tên khách", text: $name)
                MoneyInput(title: "Tổng đơn", text: $total)
                TextField("Điện thoại", text: $phone).keyboardType(.phonePad)
                TextField("Địa chỉ", text: $address); TextField("Ghi chú", text: $note, axis: .vertical)
                Button("Lưu thông tin") {
                    if store.change({ ledger in
                        guard let i = ledger.orders.firstIndex(where: { $0.id == order.id }), !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DeliveryError.invalid("Thiếu tên / mã phiếu.") }
                        let old = ledger.orders[i]
                        ledger.orders[i].code = code.trimmingCharacters(in: .whitespacesAndNewlines); ledger.orders[i].customer = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        ledger.orders[i].total = try VND.parse(total); ledger.orders[i].phone = phone; ledger.orders[i].address = address; ledger.orders[i].note = note
                        ledger.orders[i].revision += 1
                        let before = "\(old.code) · \(old.customer) · \(old.total) · \(old.phone) · \(old.address) · \(old.note)"
                        let after = "\(code) · \(name) · \(total) · \(phone) · \(address) · \(note)"
                        ledger.record("Sửa hồ sơ", orderID: order.id, "Trước: \(before)\nSau: \(after)")
                    }) { dismiss() }
                }
            }.sendeliNavigationTitle("Sửa hồ sơ").navigationBarTitleDisplayMode(.inline).toolbar { CloseSheet { dismiss() } }
        }
    }
}

struct SettlementView: View {
    let order: DeliveryOrder
    @EnvironmentObject private var store: DeliveryStore
    @Environment(\.dismiss) private var dismiss
    @State private var outcome: DeliveryOutcome
    @State private var mode: PaymentMode
    @State private var cash: String
    @State private var bank: String
    @State private var date: Date
    @State private var note: String
    @State private var route: DeliveryRoute?
    @State private var pending: Settlement?
    @State private var confirm = false
    init(order: DeliveryOrder) {
        self.order = order
        _route = State(initialValue: order.settlement?.route)
        _outcome = State(initialValue: order.outcome); _mode = State(initialValue: order.settlement?.mode ?? .none)
        _cash = State(initialValue: String(order.cash)); _bank = State(initialValue: String(order.bank))
        _date = State(initialValue: order.settlement?.at ?? Date()); _note = State(initialValue: order.settlement?.note ?? "")
    }
    private var remaining: Int64? { guard let a = try? VND.parse(cash), let b = try? VND.parse(bank) else { return nil }; return order.total - a - b }
    var body: some View {
        NavigationStack {
            Form {
                Section(order.displayCustomer) {
                    LabeledContent("Tổng đơn", value: VND.format(order.total))
                    Picker("Kết quả giao", selection: $outcome) { ForEach(DeliveryOutcome.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.accessibilityIdentifier("settle.outcome")
                    Picker("Thanh toán", selection: $mode) { ForEach(PaymentMode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.accessibilityIdentifier("settle.mode")
                    Picker("Nhánh giao", selection: $route) {
                        Text("Dữ liệu cũ / chưa phân loại").tag(Optional<DeliveryRoute>.none)
                        ForEach(DeliveryRoute.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                    }
                    DatePicker("Thời điểm chốt", selection: $date, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                }
                Section("Số tiền thực tế · giá trị tổng đã ghi nhận") {
                    MoneyInput(title: "Tiền mặt", text: $cash, identifier: "settle.cash")
                    MoneyInput(title: "CK khách báo", text: $bank, identifier: "settle.bank")
                    if let remaining {
                        LabeledContent(remaining < 0 ? "Ghi nhận thừa" : "Còn theo ghi nhận", value: VND.format(abs(remaining)))
                            .foregroundStyle(remaining == 0 ? .green : .orange).accessibilityIdentifier("settle.remaining")
                    }
                    Button("Thu đủ bằng tiền mặt") { cash = String(order.total); bank = "0"; mode = .cash; route = .cashFull }
                    Button("CK sau, chưa nhận khoản nào") { cash = "0"; bank = "0"; mode = .deferred; route = .transferLater }
                }
                Section("Ghi chú / lý do hoãn, thất bại") { TextField("Nội dung", text: $note, axis: .vertical).lineLimit(3...6).accessibilityIdentifier("settle.note") }
                Section {
                    Button("Lưu chốt giao / tiền") {
                        do {
                            let value = Settlement(outcome: outcome, mode: mode, cash: try VND.parse(cash), bank: try VND.parse(bank), note: note, at: date, route: outcome == .delivered ? route : nil)
                            try value.validate(total: order.total)
                            pending = value; confirm = true
                        } catch { store.message = error.localizedDescription }
                    }.accessibilityIdentifier("settle.save")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .sendeliNavigationTitle("Chốt giao / thu tiền").navigationBarTitleDisplayMode(.inline)
            .alert("Lưu điều chỉnh giao / tiền?", isPresented: $confirm) {
                Button("Xác nhận lưu") { if let pending, store.change({ try $0.settle(order.id, value: pending) }) { dismiss() } }
                Button("Kiểm tra lại", role: .cancel) {}
            } message: {
                if let pending { Text("\(pending.outcome.rawValue) · TM \(VND.format(pending.cash)) · CK \(VND.format(pending.bank)). Đây là tổng khoản đã thu của đơn, không cộng thêm lần nữa.") }
            }
            .toolbar {
                CloseSheet { dismiss() }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Xong") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }.accessibilityIdentifier("keyboard.done")
                }
            }
        }
    }
}

struct OrderReportView: View {
    let id: UUID
    var didSend: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @AppStorage(OriginalPhotoPolicy.key) private var photoPolicy = OriginalPhotoPolicy.ask.rawValue
    @StateObject private var presenter = ReportSharePresenter()
    @State private var savingReportPhotos = false
    @State private var originals: [String: String] = [:]
    @State private var askCleanup = false
    @EnvironmentObject private var store: DeliveryStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var text = ""
    @State private var selectedIDs: [UUID] = []
    @State private var initialized = false
    @State private var prepared: DeliveryReport?
    @State private var confirm = false
    @State private var copied = false
    @State private var preview: URL?
    @State private var choosingImages = false
    @State private var draftSaved = false
    var body: some View {
        List {
            if let order = store.order(id) {
                Section("Nội dung gửi") {
                    TextEditor(text: $text).frame(minHeight: 85).accessibilityIdentifier("report.text")
                    HStack {
                        Button(copied ? "Đã sao chép" : "Sao chép") { UIPasteboard.general.string = text; copied = true }
                        Spacer()
                        Button("Điền lại") { text = order.shareText(); prepared = nil }
                    }.buttonStyle(.borderless)
                    Button(draftSaved ? "Đã lưu nháp" : "Lưu nháp") {
                        if store.change({ try $0.saveReportDraft(id, text: text, evidenceIDs: selectedIDs) }, success: "Đã lưu bản nháp báo cáo") { draftSaved = true }
                    }
                }
                ForEach(order.requiredReportRoles.filter { role in !order.activeEvidence.contains { $0.role == role } }, id: \.self) { role in
                    Section(role.rawValue) { EvidencePicker(title: "Bổ sung ảnh") { url, asset in await store.attach(url, role: role, to: id, asset: asset) } }
                }
                Section("Ảnh gửi · \(selectedIDs.count)/\(DeliveryReport.maxImages)") {
                    if selectedIDs.count > DeliveryReport.maxImages {
                        Text("Bỏ bớt ảnh để gửi tối đa \(DeliveryReport.maxImages) ảnh mỗi lần.").foregroundStyle(.orange)
                    }
                    if selectedIDs.count == DeliveryReport.maxImages && order.shareableEvidence.count > selectedIDs.count {
                        Text("Đã chọn đủ 4 ảnh. Để thêm ảnh khác trong hồ sơ, bỏ một ảnh rồi bấm Chọn ảnh gửi.").font(.caption)
                    }
                    ForEach(selectedIDs, id: \.self) { fileID in
                        if let file = order.orderedEvidence.first(where: { $0.id == fileID }) {
                            HStack(spacing: 12) {
                                OrderPhoto(order: order, file: file, height: 75).frame(width: 95)
                                Text(file.role.rawValue).font(.subheadline)
                                Spacer(minLength: 0)
                                Button {
                                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { selectedIDs.removeAll { $0 == file.id } }
                                } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).font(.title3) }
                                    .buttonStyle(.borderless).accessibilityLabel("Bỏ ảnh khỏi lần gửi")
                                    .accessibilityIdentifier("report.remove.\(file.role.rawValue)")
                            }
                        }
                    }
                    Button { choosingImages = true } label: { Label("Chọn ảnh gửi", systemImage: "plus") }.accessibilityIdentifier("report.chooseImages")
                    Button("Chia sẻ vào nhóm") { startShare(includeText: true) }
                        .buttonStyle(SweepPill())
                        .disabled(order.settlement == nil || store.busy || selectedIDs.count > DeliveryReport.maxImages).accessibilityIdentifier("report.share")
                    if !selectedIDs.isEmpty {
                        Text("Sendeli sao chép lời báo cáo khi chia sẻ vào nhóm. Sếp có thể dán lời này trong Zalo.").font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Chỉ gửi ảnh") { startShare(includeText: false) }.disabled(selectedIDs.isEmpty || store.busy || selectedIDs.count > DeliveryReport.maxImages)
                    if !selectedIDs.isEmpty {
                        Button("Lưu ảnh để gửi từ Zalo") { saveReportPhotos() }
                            .disabled(savingReportPhotos || store.busy || selectedIDs.count > DeliveryReport.maxImages)
                    }
                }
                if let prepared, prepared.text == text,
                   (prepared.contentKey.map { $0 == order.reportContentKey } ?? (prepared.revision == order.revision)),
                   prepared.evidenceIDs == selectedIDs {
                    Section {
                        Button(order.reportSent ? "Đã xác nhận gửi" : "Đã gửi nhóm…") { confirm = true }
                            .disabled(order.reportSent).accessibilityIdentifier("report.ack")
                    }
                    if !order.reportSent && selectedIDs.count > 1 {
                        Section("Gửi riêng ảnh còn thiếu") {
                            ForEach(Array(selectedIDs.enumerated()), id: \.element) { index, fileID in
                                if let file = order.shareableEvidence.first(where: { $0.id == fileID }) {
                                    Button("Gửi ảnh \(index + 1) · \(file.role.rawValue)") {
                                        startShare(includeText: false, only: fileID)
                                    }
                                    .accessibilityIdentifier("report.retryImage.\(index + 1)")
                                }
                            }
                        }
                    }
                }
            }
        }
        .sendeliNavigationTitle("Chia sẻ đơn").navigationBarTitleDisplayMode(.inline)
        .disabled(store.busy)
        .onAppear {
            guard !initialized, let order = store.order(id) else { return }; initialized = true
            let composition = order.reportComposition
            text = composition.text; selectedIDs = composition.evidenceIDs
            if let report = order.reports.last,
               (report.contentKey.map { $0 == order.reportContentKey } ?? (report.revision == order.revision)),
               report.text == text, report.evidenceIDs == selectedIDs {
                prepared = report
            }
        }
        .task(id: text + selectedIDs.map(\.uuidString).joined()) {
            guard initialized, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            do { try await Task.sleep(for: .milliseconds(600)); try Task.checkCancellation() } catch { return }
            saveDraft()
        }
        .onDisappear { saveDraft() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { saveDraft() } }
        .onChange(of: selectedIDs) { _, _ in draftSaved = false; saveDraft() }
        .onChange(of: text) { _, _ in copied = false; draftSaved = false }
        .onChange(of: store.order(id)?.shareText()) { _, caption in if let caption { text = caption; prepared = nil } }
        .onChange(of: store.order(id)?.orderedEvidence.map(\.id)) { previous, ids in
            let valid = Set(ids ?? []), old = Set(previous ?? [])
            selectedIDs.removeAll { !valid.contains($0) }
            if let order = store.order(id) {
                for added in order.shareableEvidence.map(\.id) where !old.contains(added) && !selectedIDs.contains(added) {
                    guard selectedIDs.count < DeliveryReport.maxImages else { break }
                    selectedIDs.append(added)
                }
            }
            prepared = nil
        }
        .sheet(isPresented: $choosingImages) {
            NavigationStack {
                List {
                    if let order = store.order(id) {
                        Text("Đã chọn \(selectedIDs.count) ảnh · tối đa \(DeliveryReport.maxImages)")
                        ForEach(order.shareableEvidence) { file in
                            HStack {
                                OrderPhoto(order: order, file: file, height: 75).frame(width: 100)
                                Button {
                                    if selectedIDs.contains(file.id) { selectedIDs.removeAll { $0 == file.id } }
                                    else if selectedIDs.count < DeliveryReport.maxImages { selectedIDs.append(file.id) }
                                } label: {
                                    HStack {
                                        Text(file.role.rawValue)
                                        Spacer()
                                        Image(systemName: selectedIDs.contains(file.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(.green)
                                    }
                                }.buttonStyle(.borderless)
                                .disabled(!selectedIDs.contains(file.id) && selectedIDs.count >= DeliveryReport.maxImages)
                                .accessibilityIdentifier("report.select.\(file.role.rawValue)")
                            }
                        }
                    }
                }.sendeliNavigationTitle("Chọn ảnh gửi").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Xong") { choosingImages = false }.accessibilityIdentifier("report.imagesDone") } }
            }
        }
        .background(ReportShareAnchor(presenter: presenter).allowsHitTesting(false))
        .confirmationDialog("Xoá ảnh gốc đã gửi khỏi thư viện Ảnh?", isPresented: $askCleanup,
                            titleVisibility: .visible) {
            Button("Cho phép một lần", role: .destructive) { deleteOriginals() }
            Button("Giữ ảnh", role: .cancel) { leaveReport() }
        } message: { Text("Bản chứng từ trong Sendeli vẫn được lưu. iOS có thể yêu cầu xác nhận xoá.") }
        .quickLookPreview($preview)
        .alert("Nhóm Zalo đã nhận đủ báo cáo?", isPresented: $confirm) {
            Button("Đúng, đã gửi") { if let prepared { acknowledge(prepared) } }
            Button("Chưa gửi", role: .cancel) {}
        } message: { Text("Kiểm tra đủ \(prepared?.evidenceIDs.count ?? 0) ảnh đã chọn trước khi xác nhận.") }
    }
    private func saveDraft() {
        guard initialized, !store.busy, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        _ = store.change { try $0.saveReportDraft(id, text: text, evidenceIDs: selectedIDs) }
    }
    private func acknowledge(_ report: DeliveryReport) {
        guard store.change({ try $0.acknowledgeReport(id, reportID: report.id) }), let order = store.order(id) else { return }
        let selected = Set(report.evidenceIDs)
        originals = ReportOriginals.candidates(order.activeEvidence.filter { selected.contains($0.id) })
        guard !originals.isEmpty, photoPolicy != OriginalPhotoPolicy.keep.rawValue else { leaveReport(); return }
        askCleanup = true
    }
    private func deleteOriginals() {
        let references = originals
        Task {
            do { try await ReportOriginals.delete(references) }
            catch { store.message = error.localizedDescription }
            leaveReport()
        }
    }
    private func leaveReport() {
        if let didSend { didSend() } else { dismiss() }
    }
    private func saveReportPhotos() {
        guard !savingReportPhotos else { return }
        savingReportPhotos = true
        Task {
            defer { savingReportPhotos = false }
            guard let (report, images) = await store.prepareReport(id, text: text, evidenceIDs: selectedIDs) else { return }
            prepared = report
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                store.message = "Cho phép Sendeli thêm ảnh trong Cài đặt để lưu bộ ảnh này."
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    for data in images {
                        let request = PHAssetCreationRequest.forAsset()
                        request.addResource(with: .photo, data: data, options: nil)
                    }
                }
                UIPasteboard.general.string = report.text
                store.message = "Đã lưu \(images.count) ảnh và sao chép lời báo cáo. Mở nhóm Zalo và chọn ảnh vừa lưu."
            } catch { store.message = error.localizedDescription }
        }
    }
    private func startShare(includeText: Bool, only fileID: UUID? = nil) {
        Task {
            guard store.change({ try $0.saveReportDraft(id, text: text, evidenceIDs: selectedIDs) }),
                  let (report, images) = await store.prepareReport(id, text: text, evidenceIDs: selectedIDs, only: fileID) else { return }
            prepared = report
            do {
                let payload = try ReportAttachments(report: report, jpegs: images, includeText: includeText, only: fileID)
                if let caption = payload.caption, !payload.images.isEmpty { UIPasteboard.general.string = caption }
                try presenter.present(payload) { activity, completed, error in
                    if let error {
                        store.message = "SHR-006 · " + error.localizedDescription + " · Bản nháp vẫn còn. Kiểm tra và thử chia sẻ lại."
                        SmartDiagnostics.shared.record("SHR-006", stage: "share_completion", error: error)
                    }
                    else if ReportShareResult.requiresReceiptCheck(activity: activity?.rawValue, completed: completed, failed: false) {
                        confirm = true
                    } else if !completed {
                        SmartDiagnostics.shared.record("SHR-007", stage: "share_not_completed")
                    }
                }
            } catch {
                store.message = "SHR-008 · " + error.localizedDescription + " · Bản nháp vẫn còn."
                SmartDiagnostics.shared.record("SHR-008", stage: "share_present", error: error)
            }
        }
    }
}

struct OrderHistoryView: View {
    let id: UUID
    @EnvironmentObject private var store: DeliveryStore
    var body: some View {
        List(store.ledger.audit.filter { $0.orderID == id }.reversed()) { item in
            VStack(alignment: .leading, spacing: 6) {
                Text(item.action).font(.headline)
                Text(item.at.formatted(date: .numeric, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                Text(item.detail).font(.caption).textSelection(.enabled)
            }
        }.sendeliNavigationTitle("Lịch sử hồ sơ")
    }
}
