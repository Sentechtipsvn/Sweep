import Foundation
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics
import OSLog

enum InvoiceImageEncoder {
    struct Source {
        let input: CGImageSource
        let index: Int
        let width: Int
        let height: Int
        let orientation: Int
        let type: String

        init(_ url: URL) throws {
            guard let image = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  CGImageSourceGetCount(image) > 0, let type = CGImageSourceGetType(image) as String? else {
                throw DeliveryError.invalid("Không đọc được ảnh chứng từ.")
            }
            let index = CGImageSourceGetPrimaryImageIndex(image)
            let props = CGImageSourceCopyPropertiesAtIndex(image, index, nil) as? [CFString: Any]
            guard let width = props?[kCGImagePropertyPixelWidth] as? Int, let height = props?[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0, width <= 120_000_000 / height else { throw DeliveryError.invalid("Kích thước ảnh không hợp lệ.") }
            self.input = image
            self.index = index
            self.type = type
            self.width = width
            self.height = height
            self.orientation = props?[kCGImagePropertyOrientation] as? Int ?? 1
        }

        func pixels(longEdge: Int) throws -> CGImage {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: min(longEdge, max(width, height)),
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let pixels = CGImageSourceCreateThumbnailAtIndex(input, index, options as CFDictionary) else {
                throw DeliveryError.invalid("Không giải mã được ảnh phiếu.")
            }
            return pixels
        }
    }

    private static let targetBytes = 1_000_000

    static func shareJPEG(_ url: URL, position: Int, count: Int) throws -> Data {
        let source = try Source(url)
        let originalSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let data: Data
        if source.type == UTType.jpeg.identifier, source.orientation == 1,
           max(source.width, source.height) <= 2560, originalSize <= targetBytes,
           let clean = strippedJPEG(source) {
            data = clean
        } else {
            data = try adaptiveJPEG(source)
        }
        guard let output = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(output) as String? == UTType.jpeg.identifier,
              CGImageSourceGetStatusAtIndex(output, 0) == .statusComplete,
              CGImageSourceCreateThumbnailAtIndex(output, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 32
              ] as CFDictionary) != nil else {
            throw DeliveryError.invalid("Không kiểm tra được tệp JPEG chia sẻ.")
        }
        #if DEBUG
        let props = CGImageSourceCopyPropertiesAtIndex(output, 0, nil) as? [CFString: Any]
        let width = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let actual = data.count
        let reduction = (1 - Double(actual) / Double(max(originalSize, 1))) * 100
        Logger(subsystem: "com.sentechtipsvn.sweep", category: "ReportImages").debug("image=\(position)/\(count) type=\(source.type, privacy: .public) px=\(source.width)x\(source.height) bytes=\(originalSize) -> JPEG px=\(width)x\(height) bytes=\(actual) saved_pct=\(reduction)")
        #endif
        return data
    }

    /// ImageIO copies JPEG scan data without recompression. Replace source metadata
    /// with an empty metadata object, and disable embedded thumbnails and GPS/XMP.
    private static func strippedJPEG(_ source: Source) -> Data? {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: CGImageMetadataCreateMutable(),
            kCGImageMetadataShouldExcludeGPS: true, kCGImageMetadataShouldExcludeXMP: true,
            kCGImageDestinationEmbedThumbnail: false
        ]
        guard CGImageDestinationCopyImageSource(writer, source.input, options as CFDictionary, nil),
              let output = CGImageSourceCreateWithData(data, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(output, 0, nil) as? [CFString: Any],
              props[kCGImagePropertyGPSDictionary] == nil, props[kCGImagePropertyIPTCDictionary] == nil,
              props[kCGImagePropertyExifDictionary] == nil, props[kCGImagePropertyTIFFDictionary] == nil else { return nil }
        return data as Data
    }

    private static func adaptiveJPEG(_ source: Source) throws -> Data {
        let initialEdge = min(2560, max(source.width, source.height))
        for edge in Set([initialEdge, min(2048, initialEdge)]).sorted(by: >) {
            let thumb = try source.pixels(longEdge: edge)
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: nil, width: thumb.width, height: thumb.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
                throw DeliveryError.invalid("Không chuẩn bị được ảnh chia sẻ.")
            }
            let bounds = CGRect(x: 0, y: 0, width: thumb.width, height: thumb.height)
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(bounds)
            ctx.draw(thumb, in: bounds)
            guard let pixels = ctx.makeImage() else { throw DeliveryError.invalid("Không tạo được ảnh chia sẻ.") }
            for quality in [0.85, 0.8, 0.75] {
                let bytes = NSMutableData()
                guard let writer = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil) else { throw DeliveryError.invalid("Không tạo được JPEG.") }
                CGImageDestinationAddImage(writer, pixels, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                guard CGImageDestinationFinalize(writer) else { throw DeliveryError.invalid("Không ghi được JPEG.") }
                if bytes.length <= targetBytes || (edge <= 2048 && quality == 0.75) { return bytes as Data }
            }
        }
        throw DeliveryError.invalid("Không tạo được bản ảnh để gửi.")
    }
}
