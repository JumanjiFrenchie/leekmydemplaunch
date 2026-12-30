import Foundation
import XCTest
@testable import GoldenGateCore

final class WinMacPresetTests: XCTestCase {
    func testWinMacLoggingOverridesGenericFilterWithoutOverridingExplicitChoice() {
        let profile = AppProfile(name: "Title", executablePath: "/tmp/title.exe",
                                 bottleName: "gg-title", backend: .winMacMetal)
        let inherited = LaunchBroker.winMacLaunchEnvironment(for: profile, baseEnvironment: ["RUST_LOG": "warn"])
        XCTAssertEqual(inherited["WINMAC_LOG"], "info")
        let explicit = LaunchBroker.winMacLaunchEnvironment(for: profile, baseEnvironment: ["WINMAC_LOG": "warn"])
        XCTAssertEqual(explicit["WINMAC_LOG"], "warn")
    }
    func testBalancedDefaultsAndExplicitOverrides() {
        let profile = AppProfile(name: "Title", executablePath: "/tmp/title.exe",
                                 bottleName: "gg-title", backend: .winMacMetal)
        let env = LaunchBroker.winMacLaunchEnvironment(
            for: profile, baseEnvironment: ["WINMAC_METAL_RETINA": "1"],
            extraValues: ["WINMAC_DRAW_SCALE": "0.8"]
        )
        XCTAssertEqual(env["WINMAC_UPSCALER_MODE"], "58%")
        XCTAssertEqual(env["WINMAC_FIDELITYFX_METALFX"], "temporal")
        XCTAssertEqual(env["WINMAC_METALFX_FG"], "0")
        XCTAssertEqual(env["WINMAC_METAL_RETINA"], "1")
        XCTAssertEqual(env["WINMAC_DRAW_SCALE"], "0.8")
    }

    func testSavedPresetLeavesGraphicsDefaultsAlone() {
        let profile = AppProfile(name: "Title", executablePath: "/tmp/title.exe",
                                 bottleName: "gg-title", backend: .winMacMetal, winMacPreset: .saved)
        let env = LaunchBroker.winMacLaunchEnvironment(for: profile, baseEnvironment: [:])
        XCTAssertNil(env["WINMAC_UPSCALER_MODE"])
        XCTAssertEqual(env["WINMAC_METALFX_FG"], "0")
    }

    func testLegacyWinMacProfileGetsPreset() throws {
        let json = """
        {"id":"00000000-0000-0000-0000-000000000001","name":"Title","executablePath":"/tmp/a.exe","bottleName":"gg-1","backend":"winmac-metal","createdAt":"2026-12-29T00:00:00Z"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(AppProfile.self, from: Data(json.utf8)).winMacPreset, .metalBalanced)
    }
}
