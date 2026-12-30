import Foundation

/// A snapshot of the latest WinMac frame summary. Missing fields stay unknown.
public struct FrameTelemetry: Equatable, Sendable {
    public let fps: Double?
    public let frameMS: Double?
    public let gpuMS: Double?
    public let worstMS: Double?
    public let gpuErrors: Double?
    public let skipped: Double?

    public static func parse(_ text: String) -> FrameTelemetry? {
        guard let line = text.split(separator: "\n").last(where: { $0.contains("metal frame summary") }) else {
            return nil
        }
        let clean = String(line).replacingOccurrences(of: "\\u001B\\[[0-9;]*m", with: "", options: .regularExpression)
        var fields: [String: Double] = [:]
        for token in clean.split(whereSeparator: { $0.isWhitespace }) {
            let pair = token.split(separator: "=", maxSplits: 1)
            if pair.count == 2, let number = Double(pair[1]), number.isFinite {
                fields[String(pair[0])] = number
            }
        }
        guard fields["fps"] != nil else { return nil }
        return FrameTelemetry(fps: fields["fps"], frameMS: fields["frame_ms"], gpuMS: fields["gpu_ms"],
                              worstMS: fields["worst_ms"], gpuErrors: fields["gpu_errors"], skipped: fields["skipped"])
    }

    /// Read only a bounded tail, so long sessions do not grow the launcher's memory use.
    public static func read(from url: URL) -> FrameTelemetry? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        do {
            let size = try file.seekToEnd()
            let start = size > 262_144 ? size - 262_144 : 0
            try file.seek(toOffset: start)
            let data = try file.read(upToCount: 262_144) ?? Data()
            var text = String(decoding: data, as: UTF8.self)
            if start > 0, let newline = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: newline)...])
            }
            return parse(text)
        } catch {
            return nil
        }
    }
}
