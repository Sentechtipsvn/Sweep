import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Own the provider's bytes before its read grant expires. Existing evidence containers
/// support JPEG, PNG and HEIF. Other decodable formats use their full-size primary still.
enum IncomingInvoiceImage {
    static func copy(from source: URL, directory: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let (_, bytes) = try EvidenceFiles.hash(source)
        if let ext = try? EvidenceFiles.imageExtension(source) {
            let result = directory.appendingPathComponent(UUID().uuidString + "." + ext)
            do {
                try FileManager.default.copyItem(at: source, to: result)
                guard try result.resourceValues(forKeys: [.fileSizeKey]).fileSize == Int(bytes) else {
                    throw DeliveryError.invalid("Bản sao ảnh chưa đủ dữ liệu.")
                }
                return result
            } catch { try? FileManager.default.removeItem(at: result); throw error }
        }
        let info = try InvoiceImageEncoder.Source(source)
        let pixels = try info.pixels(longEdge: max(info.width, info.height))
        let result = directory.appendingPathComponent(UUID().uuidString + ".png")
        do {
            guard let writer = CGImageDestinationCreateWithURL(result as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw DeliveryError.invalid("Không tạo được ảnh phiếu.")
            }
            CGImageDestinationAddImage(writer, pixels, nil)
            guard CGImageDestinationFinalize(writer) else { throw DeliveryError.invalid("Không ghi được ảnh phiếu.") }
            _ = try EvidenceFiles.hash(result)
            return result
        } catch { try? FileManager.default.removeItem(at: result); throw error }
    }

    static func copy(data: Data, directory: URL = FileManager.default.temporaryDirectory) throws -> URL {
        guard !data.isEmpty, data.count <= EvidenceFiles.maximumBytes else { throw DeliveryError.invalid("Ảnh chia sẻ trống hoặc vượt 80 MB.") }
        let source = directory.appendingPathComponent(UUID().uuidString + ".incoming")
        defer { try? FileManager.default.removeItem(at: source) }
        try data.write(to: source, options: .atomic)
        return try copy(from: source, directory: directory)
    }
}
