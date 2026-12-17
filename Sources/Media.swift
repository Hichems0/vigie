import CoreImage
import Foundation
import ImageIO

/// Photos and clips live in ~/Pictures/Vigie/<day>/. Messages can only attach files from
/// folders it is allowed to read, and ~/Pictures is one of them.
enum Media {
    static let folder: URL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Vigie", isDirectory: true)

    static func newURL(prefix: String, ext: String, date: Date = Date()) -> URL {
        let day = folder.appendingPathComponent(Fmt.day(date), isDirectory: true)
        try? FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        let base = "\(prefix)-\(Fmt.fileStamp(date))"
        var url = day.appendingPathComponent("\(base).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = day.appendingPathComponent("\(base)-\(n).\(ext)")
            n += 1
        }
        return url
    }

    static func saveJPEG(_ pb: CVPixelBuffer, to url: URL, context: CIContext) -> Bool {
        let image = CIImage(cvPixelBuffer: pb)
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let data = context.jpegRepresentation(of: image, colorSpace: space, options: [quality: 0.75])
        else { return false }
        return (try? data.write(to: url)) != nil
    }

    static func freeDiskGB() -> Double {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return Double(values?.volumeAvailableCapacityForImportantUsage ?? 0) / 1_000_000_000
    }

    /// Deletes the oldest recordings until the folder fits in `megabytes`
    /// (and keeps at least 1 GB free on the disk).
    static func enforceLimit(megabytes: Int) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: keys) else { return }
        var files: [(url: URL, size: Int, date: Date)] = []
        for case let url as URL in walker {
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            files.append((url, v.fileSize ?? 0, v.contentModificationDate ?? .distantPast))
        }
        files.sort { $0.date < $1.date }
        var total = files.reduce(0) { $0 + $1.size }
        let limit = megabytes * 1_000_000
        var free = freeDiskGB()
        for file in files {
            guard total > limit || free < 1 else { break }
            try? fm.removeItem(at: file.url)
            total -= file.size
            free += Double(file.size) / 1_000_000_000
        }
        // Remove day folders left empty.
        if let days = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            for day in days where (try? fm.contentsOfDirectory(atPath: day.path))?.isEmpty == true {
                try? fm.removeItem(at: day)
            }
        }
    }
}
