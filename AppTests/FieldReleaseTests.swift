import UIKit
import XCTest
import UniformTypeIdentifiers
@testable import Sweep

@MainActor
final class FieldReleaseTests: XCTestCase {
    func testFourJPEGProvidersReturnImageDataAndFilesInOrder() async throws {
        let colors: [UIColor] = [.red, .green, .blue, .orange]
        let images = try colors.map { color in
            let image = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
            }
            return try XCTUnwrap(image.jpegData(compressionQuality: 0.85))
        }
        for count in 1...4 {
            let caption: String? = count.isMultiple(of: 2) ? "Báo cáo" : nil
            let config = ReportAttachments(images: Array(images.prefix(count)), caption: caption).configuration()
            let providers = config.itemProvidersForActivityItemsConfiguration
            XCTAssertEqual(providers.count, count)
            XCTAssertEqual(config.metadataProvider?(.messageBody) as? String, caption)
            for (index, provider) in providers.enumerated() {
                XCTAssertEqual(provider.suggestedName, String(format: "Sendeli-%03d.jpg", index + 1))
                for type in [UTType.jpeg, .image] {
                    XCTAssertTrue(provider.hasItemConformingToTypeIdentifier(type.identifier))
                    let data: Data = try await withCheckedThrowingContinuation { done in
                        provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
                            do {
                                if let error { throw error }
                                done.resume(returning: try XCTUnwrap(data))
                            } catch { done.resume(throwing: error) }
                        }
                    }
                    XCTAssertEqual(data, images[index])
                    XCTAssertNotNil(UIImage(data: data)?.cgImage)
                }
                let file: Data = try await withCheckedThrowingContinuation { done in
                    provider.loadFileRepresentation(forTypeIdentifier: UTType.jpeg.identifier) { url, error in
                        do {
                            if let error { throw error }
                            done.resume(returning: try Data(contentsOf: XCTUnwrap(url)))
                        } catch { done.resume(throwing: error) }
                    }
                }
                XCTAssertEqual(file, images[index])
            }
        }
    }
    func testBatchPreparationPreservesSourceOrderAndRejectsAMissingAttachment() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DeliveryStore(root: root)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 3200, height: 2000), format: format)
        var order = DeliveryOrder(code: "QA", customer: "Khách kiểm thử", total: 1)
        for index in 0..<5 {
            let image = renderer.image { context in
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 3200, height: 2000))
                for y in stride(from: 40, to: 1950, by: 36) {
                    let line = String(repeating: "PHIẾU \(index) · \(y)   123.456 đ     ", count: 9) as NSString
                    line.draw(at: CGPoint(x: 50, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: 25), .foregroundColor: UIColor.black])
                }
            }
            let data = try XCTUnwrap(image.jpegData(compressionQuality: 0.98))
            let input = root.appendingPathComponent("source\(index).jpg")
            try data.write(to: input)
            let file = try EvidenceFiles.importImage(input, role: .invoice, directory: store.evidenceDirectory)
            XCTAssertEqual(try Data(contentsOf: store.url(file)), data)
            order.evidence.append(file)
        }
        for count in 1...4 {
            let selected = Array(order.evidence.reversed().prefix(count))
            let report = DeliveryReport(revision: 0, text: order.customer, evidenceIDs: selected.map(\.id))
            let images = try DeliveryStore.prepareImages(report, order: order, evidence: store.evidenceDirectory)
            XCTAssertEqual(images.count, count)
            for (i, data) in images.enumerated() {
                let file = selected[i]
                try EvidenceFiles.verify(file, directory: store.evidenceDirectory)
                let url = root.appendingPathComponent("output.jpg")
                try data.write(to: url)
                let source = try InvoiceImageEncoder.Source(url)
                XCTAssertTrue([2048, 2560].contains(source.width))
                XCTAssertEqual(source.height * 8, source.width * 5)
                let bytes = try Data(contentsOf: url).count
                XCTAssertLessThan(bytes, Int(file.bytes))
                print("SEND-REPORT \(i + 1)/\(count) JPEG 3200x2000 \(file.bytes) -> \(source.width)x\(source.height) \(bytes) bytes")
                let expected = try InvoiceImageEncoder.shareJPEG(store.url(file), position: 1, count: 1)
                XCTAssertEqual(data, expected)
            }
        }
        let five = DeliveryReport(revision: 0, text: order.customer, evidenceIDs: order.evidence.map(\.id))
        XCTAssertThrowsError(try DeliveryStore.prepareImages(five, order: order, evidence: store.evidenceDirectory)) { error in
            XCTAssertTrue(error.localizedDescription.contains("tối đa 4"))
        }
        try FileManager.default.removeItem(at: store.url(order.evidence[1]))
        let report = DeliveryReport(revision: 0, text: order.customer, evidenceIDs: Array(five.evidenceIDs.prefix(4)))
        XCTAssertThrowsError(try DeliveryStore.prepareImages(report, order: order, evidence: store.evidenceDirectory)) { error in
            XCTAssertTrue(error.localizedDescription.contains("2/4"))
        }
    }

    func testManualBackupRestoresOriginalPhotoAndOrder() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DeliveryStore(root: root)
        let data = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 23, height: 41)).image { context in
            UIColor.green.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 23, height: 41))
        }.pngData())
        let input = root.appendingPathComponent("source.png")
        try data.write(to: input)
        let id = await store.create(DeliveryOrder(code: "QA", customer: "Mẫu", total: 123), image: input, signedAt: nil)
        let orderID = try XCTUnwrap(id)
        let output = await store.exportBackup()
        let file = try XCTUnwrap(output)
        defer { try? FileManager.default.removeItem(at: file) }
        let archive = try DeliveryBackup.prepare(file, staging: root.appendingPathComponent("verify"))
        let restored = DeliveryStore(root: root.appendingPathComponent("restored"))
        let ok = await restored.restore(archive)
        XCTAssertTrue(ok)
        let evidence = try XCTUnwrap(restored.order(orderID)?.evidence.first)
        XCTAssertEqual(try Data(contentsOf: restored.url(evidence)), data)
    }

    func testScheduledArchiveRestoresOnlySelectedParts() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DeliveryStore(root: folder.appendingPathComponent("ledger"))
        XCTAssertTrue(store.change { try $0.markAttendance(Date(), state: .work) })
        let file = try await store.writeDailyBackup(to: folder, slot: Date(), parts: [.payroll])
        let archive = try DeliveryBackup.prepare(file, staging: folder.appendingPathComponent("verify"))
        XCTAssertEqual(archive.parts, [.payroll])
        XCTAssertEqual(archive.ledger.payroll, store.ledger.payroll)
        XCTAssertTrue(archive.ledger.orders.isEmpty)
    }
}
