import UIKit
import XCTest
import UniformTypeIdentifiers
@testable import Sweep

@MainActor
final class FieldReleaseTests: XCTestCase {
    private func sample(_ size: CGSize, color: UIColor, png: Bool) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return try XCTUnwrap(png ? image.pngData() : image.jpegData(compressionQuality: 0.9))
    }

    private func readObject(_ provider: NSItemProvider) async throws -> UIImage {
        try await withCheckedThrowingContinuation { done in
            provider.loadObject(ofClass: UIImage.self) { object, error in
                do {
                    if let error { throw error }
                    done.resume(returning: try XCTUnwrap(object as? UIImage))
                } catch { done.resume(throwing: error) }
            }
        }
    }

    private func readLegacyImage(_ provider: NSItemProvider) async throws -> UIImage {
        try await withCheckedThrowingContinuation { done in
            provider.loadItem(forTypeIdentifier: UTType.image.identifier, options: nil) { item, error in
                do {
                    if let error { throw error }
                    if let image = item as? UIImage { done.resume(returning: image); return }
                    let data: Data
                    if let url = item as? URL { data = try Data(contentsOf: url) }
                    else { data = try XCTUnwrap(item as? Data) }
                    done.resume(returning: try XCTUnwrap(UIImage(data: data)))
                } catch { done.resume(throwing: error) }
            }
        }
    }

    func testNativeProvidersReturnDistinctImagesOnConcurrentAndRepeatedReads() async throws {
        let sizes = [CGSize(width: 320, height: 180), CGSize(width: 200, height: 440),
                     CGSize(width: 240, height: 200), CGSize(width: 180, height: 180)]
        let colors: [UIColor] = [.red, .blue, .green, .orange]
        let jpegs = try sizes.indices.map { try sample(sizes[$0], color: colors[$0], png: false) }
        for count in 1...4 {
            let caption: String? = count.isMultiple(of: 2) ? "Báo cáo" : nil
            let config = try ReportAttachments(jpegs: Array(jpegs.prefix(count)), caption: caption).configuration()
            let providers = config.itemProvidersForActivityItemsConfiguration
            XCTAssertEqual(providers.count, count)
            XCTAssertEqual(Set(providers.compactMap(\.suggestedName)).count, count)
            XCTAssertEqual(config.metadataProvider?(.messageBody) as? String, caption)
            for index in providers.indices.reversed() {
                let provider = providers[index]
                XCTAssertTrue(provider.canLoadObject(ofClass: UIImage.self))
                XCTAssertTrue(provider.hasItemConformingToTypeIdentifier(UTType.jpeg.identifier))
                async let native = readObject(provider)
                async let legacy = readLegacyImage(provider)
                let (image, repeated) = try await (native, legacy)
                XCTAssertEqual(image.size, sizes[index])
                XCTAssertEqual(repeated.size, sizes[index])
                let file: Data = try await withCheckedThrowingContinuation { done in
                    provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, error in
                        do {
                            if let error { throw error }
                            done.resume(returning: try Data(contentsOf: XCTUnwrap(url)))
                        } catch { done.resume(throwing: error) }
                    }
                }
                XCTAssertEqual(UIImage(data: file)?.size, sizes[index])
            }
        }
        XCTAssertThrowsError(try ReportAttachments(jpegs: [jpegs[0], Data()], caption: nil))
    }

    func testActualReportSharesLandscapeSlipAndPortraitLibraryProofAndRetriesOnlyProof() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DeliveryStore(root: root)
        let slipSize = CGSize(width: 530, height: 280), proofSize = CGSize(width: 375, height: 812)
        let slip = root.appendingPathComponent("slip.jpg"), proof = root.appendingPathComponent("proof.png")
        try sample(slipSize, color: .red, png: false).write(to: slip)
        try sample(proofSize, color: .blue, png: true).write(to: proof)
        for route in [DeliveryRoute.transferNow, .transferLater] {
            let created = await store.create(DeliveryOrder(code: UUID().uuidString, customer: "Khách thử", total: 900),
                                             image: slip, signedAt: Date(), allowRepeatedImage: true)
            let id = try XCTUnwrap(created)
            if route == .transferLater { await store.attach(slip, role: .signature, to: id) }
            await store.attach(proof, role: .transfer, to: id)
            XCTAssertTrue(store.change { ledger in
                try ledger.settle(id, value: Settlement(outcome: .delivered, mode: route == .transferNow ? .bank : .deferred,
                                                       cash: 0, bank: route == .transferNow ? 900 : 0, note: "", at: Date(), route: route))
            })
            let order = try XCTUnwrap(store.order(id))
            let ids = order.defaultShareEvidenceIDs
            let proofID = try XCTUnwrap(order.shareableEvidence.first { $0.role == .transfer }?.id)
            XCTAssertEqual(ids.count, 2)
            XCTAssertEqual(ids.last, proofID)
            let result = await store.prepareReport(id, text: order.shareText(), evidenceIDs: ids)
            let (report, data) = try XCTUnwrap(result)
            let payload = try ReportAttachments(report: report, jpegs: data, includeText: true)
            let providers = payload.configuration().itemProvidersForActivityItemsConfiguration
            XCTAssertEqual(providers.count, 2)
            // Request the second (portrait) proof before the first (landscape) invoice.
            async let second = readLegacyImage(providers[1])
            async let first = readObject(providers[0])
            let (receivedProof, receivedSlip) = try await (second, first)
            XCTAssertEqual(receivedSlip.size, slipSize)
            XCTAssertEqual(receivedProof.size, proofSize)
            let retry = try ReportAttachments(report: report, jpegs: data, includeText: false, only: proofID)
            let single = retry.configuration().itemProvidersForActivityItemsConfiguration
            XCTAssertEqual(single.count, 1)
            let recovered = try await readObject(single[0])
            XCTAssertEqual(recovered.size, proofSize)
            XCTAssertNil(retry.caption)
            XCTAssertThrowsError(try ReportAttachments(report: report, jpegs: data, includeText: false, only: UUID()))
            XCTAssertThrowsError(try ReportAttachments(report: report, jpegs: [data[0]], includeText: true))
            XCTAssertEqual(store.order(id)?.reports.last?.evidenceIDs, ids)
            XCTAssertFalse(try XCTUnwrap(store.order(id)).reportSent)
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
