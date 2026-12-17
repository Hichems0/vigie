import SwiftUI

/// Live camera view with the cells that count as "changed" in red, to tune the threshold.
struct PreviewView: View {
    @ObservedObject var monitor: Monitor
    @AppStorage(Keys.threshold) private var threshold = 1.0

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if let frame = monitor.preview {
                    ZStack {
                        Image(decorative: frame.image, scale: 1).resizable()
                        Canvas { context, size in
                            let cellW = size.width / CGFloat(frame.cols)
                            let cellH = size.height / CGFloat(frame.rows)
                            for (i, changed) in frame.mask.enumerated() where changed {
                                let rect = CGRect(x: CGFloat(i % frame.cols) * cellW, y: CGFloat(i / frame.cols) * cellH,
                                                  width: cellW, height: cellH)
                                context.fill(Path(rect), with: .color(.red.opacity(0.35)))
                            }
                        }
                    }
                    .aspectRatio(CGFloat(frame.image.width) / CGFloat(frame.image.height), contentMode: .fit)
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
                Text("Red squares are what Vigie sees as movement. Walk in front of the camera: the motion value must go above the threshold. With nobody moving it must stay below.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(14)
        }
        .frame(minWidth: 520, minHeight: 420)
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
