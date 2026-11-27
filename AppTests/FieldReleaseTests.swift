import UIKit
import XCTest
import UniformTypeIdentifiers
@testable import Sweep

@MainActor
final class FieldReleaseTests: XCTestCase {
    func testThreeSelectedJPEGsAreIndependentOrderedImageAttachments() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let colors: [UIColor] = [.red, .green, .blue]
        let urls = try colors.enumerated().map { index, color in
            let image = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
            }
            let url = directory.appendingPathComponent("photo-\(index).jpg")
            try XCTUnwrap(image.jpegData(compressionQuality: 0.85)).write(to: url)
            return url
        }
        let config = ReportAttachments(images: urls, caption: "Báo cáo").configuration()
        let providers = config.itemProvidersForActivityItemsConfiguration
        XCTAssertEqual(providers.count, 3)
        XCTAssertEqual(config.metadataProvider?(.messageBody) as? String, "Báo cáo")
        for (index, provider) in providers.enumerated() {
            XCTAssertEqual(provider.suggestedName, urls[index].lastPathComponent)
            XCTAssertTrue(provider.hasItemConformingToTypeIdentifier(UTType.jpeg.identifier))
            let data: Data = try await withCheckedThrowingContinuation { done in
                provider.loadFileRepresentation(forTypeIdentifier: UTType.jpeg.identifier) { url, error in
                    do {
                        if let error { throw error }
                        done.resume(returning: try Data(contentsOf: XCTUnwrap(url)))
                    } catch { done.resume(throwing: error) }
                }
            }
            XCTAssertEqual(data, try Data(contentsOf: urls[index]))
        }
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
