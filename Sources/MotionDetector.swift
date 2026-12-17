import CoreVideo

struct MotionResult {
    /// Share of the image that changed, 0...1.
    let fraction: Double
    /// One flag per grid cell, row by row (for the preview overlay).
    let mask: [Bool]
    let cols: Int
    let rows: Int
}

/// Compares each frame with a slowly updated background image, on a coarse grid of the
/// brightness (luma) channel. Cheap enough to run several times a second.
final class MotionDetector {
    let cols = 64
    /// How much a cell's brightness (0-255) must differ from the background to count as changed.
    var cellThreshold: Float = 22
    /// Cells to ignore; applied only when its grid matches the camera's.
    var zones: Zones?

    private var background: [Float] = []

    func reset() { background = [] }

    /// `fastLearn` is for the first seconds after the camera starts, while exposure settles.
    func analyze(_ pb: CVPixelBuffer, fastLearn: Bool) -> MotionResult? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard CVPixelBufferIsPlanar(pb), let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0) else { return nil }
        let width = CVPixelBufferGetWidthOfPlane(pb, 0)
        let height = CVPixelBufferGetHeightOfPlane(pb, 0)
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        guard width >= cols, height >= 8 else { return nil }
        let rows = max(1, Int((Double(cols) * Double(height) / Double(width)).rounded()))
        let luma = base.assumingMemoryBound(to: UInt8.self)

        // Average 3x3 sample points per cell: smooths sensor noise without reading every pixel.
        let samples = 3
        let cellW = Double(width) / Double(cols)
        let cellH = Double(height) / Double(rows)
        var current = [Float](repeating: 0, count: cols * rows)
        for gy in 0..<rows {
            for gx in 0..<cols {
                var sum = 0
                for sy in 0..<samples {
                    let y = min(height - 1, Int(Double(gy) * cellH + (Double(sy) + 0.5) * cellH / Double(samples)))
                    let row = luma + y * bytesPerRow
                    for sx in 0..<samples {
                        let x = min(width - 1, Int(Double(gx) * cellW + (Double(sx) + 0.5) * cellW / Double(samples)))
                        sum += Int(row[x])
                    }
                }
                current[gy * cols + gx] = Float(sum) / Float(samples * samples)
            }
        }

        let count = current.count
        if background.count != count {
            background = current
            return MotionResult(fraction: 0, mask: [Bool](repeating: false, count: count), cols: cols, rows: rows)
        }

        // Remove a global brightness shift (auto exposure, clouds) before comparing cells.
        var meanShift: Float = 0
        for i in 0..<count { meanShift += current[i] - background[i] }
        meanShift /= Float(count)

        let ignored = zones.flatMap { $0.cols == cols && $0.rows == rows ? $0.mask : nil }
        var raw = [Bool](repeating: false, count: count)
        for i in 0..<count where ignored?[i] != true {
            raw[i] = abs(current[i] - background[i] - meanShift) > cellThreshold
        }
        let watched = max(1, count - (ignored?.filter { $0 }.count ?? 0))

        // Ignore isolated cells (noise): keep a changed cell only if a neighbour changed too.
        var mask = [Bool](repeating: false, count: count)
        var changed = 0
        for gy in 0..<rows {
            for gx in 0..<cols {
                let i = gy * cols + gx
                guard raw[i] else { continue }
                let neighbour = (gx > 0 && raw[i - 1]) || (gx < cols - 1 && raw[i + 1])
                    || (gy > 0 && raw[i - cols]) || (gy < rows - 1 && raw[i + cols])
                if neighbour {
                    mask[i] = true
                    changed += 1
                }
            }
        }
        let fraction = Double(changed) / Double(watched)

        // Learn the scene: fast while warming up, slowly where something moves so a person
        // standing still is not absorbed into the background within seconds.
        for i in 0..<count {
            let rate: Float = fastLearn ? 0.3 : (mask[i] ? 0.004 : 0.03)
            background[i] += rate * (current[i] - background[i])
        }
        return MotionResult(fraction: fraction, mask: mask, cols: cols, rows: rows)
    }
}
