import SwiftUI

/// Live camera view: moving areas in red, ignored areas darkened. Used to aim the camera,
/// tune the threshold and paint the areas to ignore (curtains, windows, screens).
struct PreviewView: View {
    @ObservedObject var monitor: Monitor
    @AppStorage(Keys.threshold) private var threshold = 1.0
    @State private var editingZones = false
    @State private var zones: Zones?
    @State private var paintValue: Bool?

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if let frame = monitor.preview {
                    cameraImage(frame)
                } else if case .problem(let message) = monitor.phase {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.white).padding()
                } else {
                    ProgressView().controlSize(.small).colorScheme(.dark)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(stateText).font(.headline)
                    Spacer()
                    Text(monitor.cameraName).foregroundStyle(.secondary)
                }
                HStack(spacing: 12) {
                    Text(String(format: "Motion %.1f %%", monitor.level))
                        .monospacedDigit()
                        .frame(width: 110, alignment: .leading)
                        .foregroundStyle(monitor.level >= threshold ? .red : .primary)
                    ProgressView(value: min(monitor.level, threshold * 3), total: threshold * 3)
                    Text(String(format: "Alert at %.1f %%", threshold))
                        .monospacedDigit()
                        .frame(width: 110, alignment: .trailing)
                }
                Slider(value: $threshold, in: 0.2...10, step: 0.1) {
                    Text("Threshold")
                }
                HStack {
                    Toggle("Paint areas to ignore", isOn: $editingZones)
                    Spacer()
                    Button("Clear Ignored Areas") {
                        guard var z = zones else { return }
                        z.mask = [Bool](repeating: false, count: z.mask.count)
                        z.save()
                        zones = z
                        monitor.reloadZones()
                    }
                    .disabled(!(zones?.mask.contains(true) ?? false))
                }
                Text(editingZones
                     ? "Click and drag over curtains, windows, screens or plants. Vigie ignores the darkened areas. Drag again over an area to watch it again."
                     : "Red squares are movement. Walk in front of the camera: the motion value must go above the threshold. With nobody moving it must stay below.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(14)
        }
        .frame(minWidth: 560, minHeight: 470)
    }

    private func cameraImage(_ frame: PreviewFrame) -> some View {
        let current = (zones?.cols == frame.cols && zones?.rows == frame.rows) ? zones : nil
        return ZStack {
            Image(decorative: frame.image, scale: 1).resizable()
            Canvas { context, size in
                let cellW = size.width / CGFloat(frame.cols)
                let cellH = size.height / CGFloat(frame.rows)
                func rect(_ i: Int) -> CGRect {
                    CGRect(x: CGFloat(i % frame.cols) * cellW, y: CGFloat(i / frame.cols) * cellH, width: cellW, height: cellH)
                }
                if let current {
                    for (i, ignored) in current.mask.enumerated() where ignored {
                        context.fill(Path(rect(i)), with: .color(.black.opacity(0.6)))
                    }
                }
                for (i, changed) in frame.mask.enumerated() where changed {
                    context.fill(Path(rect(i)), with: .color(.red.opacity(0.35)))
                }
            }
            GeometryReader { geo in
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(paintGesture(size: geo.size, cols: frame.cols, rows: frame.rows),
                             including: editingZones ? .all : .none)
            }
        }
        .aspectRatio(CGFloat(frame.image.width) / CGFloat(frame.image.height), contentMode: .fit)
        .onAppear { loadZones(frame) }
        .onChange(of: frame.cols * 1000 + frame.rows) { _ in loadZones(frame) }
    }

    private func loadZones(_ frame: PreviewFrame) {
        if zones?.cols != frame.cols || zones?.rows != frame.rows {
            zones = Zones.load(cols: frame.cols, rows: frame.rows)
        }
    }

    private func paintGesture(size: CGSize, cols: Int, rows: Int) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard size.width > 0, size.height > 0 else { return }
                var z = (zones?.cols == cols && zones?.rows == rows) ? zones! : Zones.load(cols: cols, rows: rows)
                let col = Int(value.location.x / size.width * CGFloat(cols))
                let row = Int(value.location.y / size.height * CGFloat(rows))
                guard col >= 0, col < cols, row >= 0, row < rows else { return }
                let paint = paintValue ?? !z.mask[row * cols + col]
                paintValue = paint
                // Paint a 3x3 brush so large areas are quick to cover.
                for dy in -1...1 {
                    for dx in -1...1 {
                        let c = col + dx, r = row + dy
                        if c >= 0, c < cols, r >= 0, r < rows { z.mask[r * cols + c] = paint }
                    }
                }
                zones = z
            }
            .onEnded { _ in
                paintValue = nil
                zones?.save()
                monitor.reloadZones()
            }
    }

    private var stateText: String {
        switch monitor.phase {
        case .disarmed: return "Preview only: not watching"
        case .arming: return "Arming"
        case .armed: return "Watching"
        case .problem: return "Camera problem"
        }
    }
}
