import SwiftUI
import GoldenGateCore

struct FrameTelemetryView: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            let sample = FrameTelemetry.read(from: url)
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("WinMac frame telemetry").font(.title2.bold())
                    Spacer()
                    Button("Done") { dismiss() }
                }
                if let sample {
                    metric("FPS", sample.fps)
                    metric("Frame time (ms)", sample.frameMS)
                    metric("GPU time (ms)", sample.gpuMS)
                    metric("Worst interval (ms)", sample.worstMS)
                    metric("GPU errors", sample.gpuErrors)
                    metric("Skipped", sample.skipped)
                } else {
                    Text("Waiting for a frame summary.")
                        .foregroundStyle(.secondary)
                }
                Text(url.lastPathComponent)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .padding(24)
            .frame(width: 420)
        }
    }

    private func metric(_ title: String, _ value: Double?) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value.map { $0.formatted(.number.precision(.fractionLength(0...2))) } ?? "—")
                .monospacedDigit()
        }
    }
}
