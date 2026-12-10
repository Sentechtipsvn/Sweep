import Foundation
import SwiftUI
import UniformTypeIdentifiers
import UIKit
import Darwin

struct SendeliDiagnosticEvent: Codable, Identifiable {
    let id: UUID
    let at: Date
    let code: String
    let stage: String
    let domain: String?
    let systemCode: Int?
}

struct SendeliJSONDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

@MainActor
final class SmartDiagnostics: ObservableObject {
    static let shared = SmartDiagnostics()
    private let storageKey = "sendeli.smartDiagnostics.v1"
    private let maxEvents = 200
    @Published private(set) var events: [SendeliDiagnosticEvent]

    private init() {
        let key = "sendeli.smartDiagnostics.v1"
        let existing = UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode([SendeliDiagnosticEvent].self, from: $0) } ?? []
        events = Array(existing.suffix(200))
    }

    // Stage and code are fixed strings supplied by code. Never record descriptions,
    // filenames, customer details, images, coordinates, raw profiles or identifiers.
    func record(_ code: String, stage: String, error: Error? = nil) {
        let ns = error.map { $0 as NSError }
        let now = Date()
        if let last = events.last, last.code == code, last.stage == stage,
           last.domain == ns?.domain, last.systemCode == ns?.code,
           now.timeIntervalSince(last.at) < 60 { return }
        events.append(SendeliDiagnosticEvent(id: UUID(), at: now, code: code, stage: stage,
                                            domain: ns?.domain, systemCode: ns?.code))
        if events.count > maxEvents { events.removeFirst(events.count - maxEvents) }
        persist()
    }

    func clear() {
        events = []
        UserDefaults.standard.removeObject(forKey: storageKey)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(events) { UserDefaults.standard.set(data, forKey: storageKey) }
    }

    private struct Report: Encodable {
        let schemaVersion: Int
        let exportedAt: Date
        let version: String
        let build: String
        let deviceModel: String
        let hardware: String
        let os: String
        let renewal: RenewalDiagnostics
        let events: [SendeliDiagnosticEvent]
    }

    func document(renewal: RenewalDiagnostics) throws -> SendeliJSONDocument {
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { buffer in
            String(decoding: buffer.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        let report = Report(schemaVersion: 1, exportedAt: Date(),
                            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
                            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
                            deviceModel: UIDevice.current.model, hardware: machine,
                            os: UIDevice.current.systemVersion, renewal: renewal, events: events)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return SendeliJSONDocument(data: try encoder.encode(report))
    }
}
