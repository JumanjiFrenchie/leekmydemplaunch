import Foundation
import XCTest
@testable import GoldenGateCore

final class FrameTelemetryTests: XCTestCase {
    func testLatestSummaryAndMissingValues() {
        let text = "metal frame summary fps=20 frame_ms=50\nmetal frame summary fps=39.5 gpu_ms=3.2 worst_ms=440 gpu_errors=0 skipped=0\n"
        let sample = FrameTelemetry.parse(text)
        XCTAssertEqual(sample?.fps, 39.5)
        XCTAssertEqual(sample?.gpuMS, 3.2)
        XCTAssertEqual(sample?.worstMS, 440)
        XCTAssertEqual(sample?.gpuErrors, 0)
        XCTAssertNil(sample?.frameMS)
    }

    func testIncompleteSummaryIsUnknown() {
        XCTAssertNil(FrameTelemetry.parse("metal frame summary fps=nan"))
        XCTAssertNil(FrameTelemetry.parse("starting runtime"))
    }

    func testANSIFormattedSummary() {
        let escape = "\u{001B}"
        let text = "metal frame summary \(escape)[3mfps\(escape)[0m=\(escape)[0m35.78 \(escape)[3mgpu_ms\(escape)[0m=\(escape)[0m0.8"
        XCTAssertEqual(FrameTelemetry.parse(text)?.fps, 35.78)
        XCTAssertEqual(FrameTelemetry.parse(text)?.gpuMS, 0.8)
    }

    func testReadsLargeLogTail() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let text = String(repeating: "other log line\n", count: 30_000) + "metal frame summary fps=40\n"
        try Data(text.utf8).write(to: url)
        XCTAssertEqual(FrameTelemetry.read(from: url)?.fps, 40)
    }

    func testProvidedRealLog() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["GOLDENGATE_TELEMETRY_LOG"],
              let expected = env["GOLDENGATE_EXPECTED_FPS"].flatMap(Double.init) else {
            throw XCTSkip("Provide a log path and independently measured FPS.")
        }
        XCTAssertEqual(FrameTelemetry.read(from: URL(fileURLWithPath: path))?.fps, expected)
    }
}
