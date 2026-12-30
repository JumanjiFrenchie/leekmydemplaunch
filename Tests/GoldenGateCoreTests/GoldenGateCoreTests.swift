import Foundation
import XCTest
@testable import GoldenGateCore

final class GoldenGateCoreTests: XCTestCase {
    func testBottleNamesAreSafePathComponents() {
        XCTAssertTrue(LaunchBroker.isValidBottleName("gg-a1b2c3d4"))
        XCTAssertTrue(LaunchBroker.isValidBottleName("App_01"))
        XCTAssertFalse(LaunchBroker.isValidBottleName(""))
        XCTAssertFalse(LaunchBroker.isValidBottleName("default"))
        XCTAssertFalse(LaunchBroker.isValidBottleName("../OtherBottle"))
        XCTAssertFalse(LaunchBroker.isValidBottleName("my/bottle"))
        XCTAssertFalse(LaunchBroker.isValidBottleName("name with spaces"))
    }

    func testLaunchArgumentsKeepPathsAsSingleArguments() {
        let profile = AppProfile(
            name: "Sample App",
            executablePath: "/Volumes/Windows Apps/Sample App.exe",
            bottleName: "gg-sample01"
        )
        let arguments = LaunchBroker.launchArguments(for: profile)

        XCTAssertEqual(Array(arguments[0...1]), ["--bottle", "gg-sample01"])
        XCTAssertEqual(Array(arguments[2...3]), ["--start", "/Volumes/Windows Apps/Sample App.exe"])
        XCTAssertTrue(arguments.contains("--no-update"))
        XCTAssertTrue(arguments.contains("--no-wait"))
    }

    func testCreateBottleArgumentsUseWindows11Template() {
        let profile = AppProfile(
            name: "Sample App",
            executablePath: "/tmp/Sample.exe",
            bottleName: "gg-sample01"
        )
        let arguments = LaunchBroker.createBottleArguments(for: profile)

        XCTAssertTrue(arguments.contains("--create"))
        XCTAssertTrue(arguments.contains("win11_64"))
        XCTAssertTrue(arguments.contains("GoldenGate: Sample App"))
    }

    func testCrossOverDetectionRequiresBothRuntimeTools() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let app = root.appendingPathComponent("CrossOver.app", isDirectory: true)
        let hosted = app
            .appendingPathComponent("Contents/SharedSupport/CrossOver", isDirectory: true)
            .appendingPathComponent("CrossOver-Hosted Application", isDirectory: true)
        try FileManager.default.createDirectory(at: hosted, withIntermediateDirectories: true)

        let wine = hosted.appendingPathComponent("wine")
        let cxbottle = hosted.appendingPathComponent("cxbottle")
        XCTAssertTrue(FileManager.default.createFile(atPath: wine.path, contents: Data()))
        XCTAssertTrue(FileManager.default.createFile(atPath: cxbottle.path, contents: Data()))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wine.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cxbottle.path)

        let infoURL = app.appendingPathComponent("Contents/Info.plist")
        let plist: [String: Any] = ["CFBundleShortVersionString": "26.3.0"]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: infoURL)

        let found = CrossOverInstallation.detect(at: [app])
        XCTAssertEqual(found?.version, "26.3.0")
        XCTAssertEqual(found?.wineURL, wine)
        XCTAssertEqual(found?.bottleToolURL, cxbottle)

        try? FileManager.default.removeItem(at: root)
    }

    func testCrossOverBottleCreationWhenEnabled() throws {
        guard ProcessInfo.processInfo.environment["GOLDENGATE_CROSSOVER_INTEGRATION"] == "1" else {
            throw XCTSkip("Set GOLDENGATE_CROSSOVER_INTEGRATION=1 to create a temporary CrossOver test bottle.")
        }
        guard let installation = CrossOverInstallation.detect() else {
            throw XCTSkip("CrossOver is not installed on this Mac.")
        }

        let profile = AppProfile(
            name: "GoldenGate Bottle Creation Smoke",
            executablePath: "/tmp/not-used-by-create.exe",
            bottleName: "gg-create-smoke-20261228"
        )
        let broker = LaunchBroker()
        let bottle = try broker.bottleURL(named: profile.bottleName)
        XCTAssertFalse(FileManager.default.fileExists(atPath: bottle.path))
        defer { try? FileManager.default.removeItem(at: bottle) }

        let result = try broker.createBottle(for: profile, using: installation)
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: bottle.appendingPathComponent("drive_c").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: bottle.appendingPathComponent("drive_c/windows/system32/notepad.exe").path))
    }

    func testCrossOverNotepadLaunchWhenEnabled() throws {
        guard ProcessInfo.processInfo.environment["GOLDENGATE_CROSSOVER_INTEGRATION"] == "1" else {
            throw XCTSkip("Set GOLDENGATE_CROSSOVER_INTEGRATION=1 to run the isolated CrossOver smoke test.")
        }
        guard let installation = CrossOverInstallation.detect() else {
            throw XCTSkip("CrossOver is not installed on this Mac.")
        }

        let bottleRoot = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GoldenGate/Bottles", isDirectory: true)
        let bottleName = "GoldenGate-Smoke-20261228"
        let notepad = bottleRoot
            .appendingPathComponent(bottleName, isDirectory: true)
            .appendingPathComponent("drive_c/windows/system32/notepad.exe")
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: notepad.path))

        func matchingNotepadPIDs() -> Set<Int> {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
            process.arguments = ["-f", "notepad.exe"]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                return Set(String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { Int($0) })
            } catch {
                return []
            }
        }

        let before = matchingNotepadPIDs()
        let profile = AppProfile(
            name: "GoldenGate Notepad Smoke",
            executablePath: notepad.path,
            bottleName: bottleName
        )
        _ = try LaunchBroker().launch(profile: profile, using: installation)
        var launched = Set<Int>()
        for _ in 0..<30 {
            Thread.sleep(forTimeInterval: 0.5)
            launched = matchingNotepadPIDs().subtracting(before)
            if !launched.isEmpty { break }
        }
        XCTAssertFalse(launched.isEmpty, "CrossOver did not leave a Notepad process running within 15 seconds.")

        for pid in launched {
            let terminate = Process()
            terminate.executableURL = URL(fileURLWithPath: "/bin/kill")
            terminate.arguments = ["-TERM", String(pid)]
            try? terminate.run()
            terminate.waitUntilExit()
        }
    }

    func testProfileStoreRoundTripsProfiles() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = ProfileStore(fileURL: root.appendingPathComponent("profiles.json"))
        let profile = AppProfile(
            name: "Notepad",
            executablePath: "/tmp/notepad.exe",
            bottleName: "gg-notepad",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )

        try store.save([profile])
        XCTAssertEqual(store.load(), [profile])
        try? FileManager.default.removeItem(at: root)
    }

    func testBackendRegistryReportsOnlyVerifiedRuntimeAsAvailable() {
        let registry = RuntimeBackendRegistry()
        let descriptors = registry.discover(crossOver: nil)
        XCTAssertEqual(descriptors.map(\.id), RuntimeBackendID.allCases)
        XCTAssertEqual(descriptors.first?.status, .unavailable(reason: "Install a licensed CrossOver copy."))
        XCTAssertFalse(descriptors.contains { descriptor in
            if case .available = descriptor.status { return true }
            return false
        })
        XCTAssertEqual(descriptors.first(where: { $0.id == .dxmt })?.role, "D3D10/11 graphics translation")
    }

    func testBackendRegistryMarksDetectedCrossOverAvailable() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let app = root.appendingPathComponent("CrossOver.app", isDirectory: true)
        let hosted = app.appendingPathComponent("Contents/SharedSupport/CrossOver/CrossOver-Hosted Application", isDirectory: true)
        try FileManager.default.createDirectory(at: hosted, withIntermediateDirectories: true)
        for name in ["wine", "cxbottle"] {
            let url = hosted.appendingPathComponent(name)
            XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: Data()))
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        let info = app.appendingPathComponent("Contents/Info.plist")
        let data = try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": "26.3.0"], format: .xml, options: 0)
        try data.write(to: info)
        defer { try? FileManager.default.removeItem(at: root) }

        let installation = try XCTUnwrap(CrossOverInstallation.detect(at: [app]))
        let crossover = RuntimeBackendRegistry().discover(crossOver: installation).first
        XCTAssertEqual(crossover?.status, .available(version: "26.3.0"))
        XCTAssertEqual(crossover?.capabilities, ["x86-windows", "x64-windows", "isolated-bottles"])
    }

    func testGraphicsRegistryKeepsDXMTExperimentalUntilWineSamplePasses() {
        let registry = GraphicsBackendRegistry()
        let entries = registry.discover(crossOverAvailable: true, dxmtNativeBuildPresent: true)
        XCTAssertEqual(entries.map(\.id), GraphicsBackendID.allCases)
        let dxmt = entries.first { $0.id == .dxmt }
        XCTAssertEqual(dxmt?.apiCoverage, "Direct3D 10/11 → Metal")
        XCTAssertEqual(dxmt?.selectable, false)
        if case .experimental(let reason) = dxmt?.status {
            XCTAssertTrue(reason.contains("Wine PE/unixlib integration"))
            XCTAssertTrue(reason.contains("sample rendering"))
        } else {
            XCTFail("DXMT must remain experimental until the complete render path is verified.")
        }
    }

    func testGraphicsRegistryKeepsFrameGenerationOffAndCrossOverAsDefault() {
        let entries = GraphicsBackendRegistry().discover(crossOverAvailable: true, dxmtNativeBuildPresent: true)
        XCTAssertEqual(entries.first?.id, .crossoverAutomatic)
        XCTAssertTrue(entries.first?.selectable == true)
        XCTAssertTrue(entries.allSatisfy { !$0.frameGenerationEnabledByDefault })
        XCTAssertFalse(entries.filter { $0.id != .crossoverAutomatic }.contains { $0.selectable })
    }

    func testWinMacDetectionAndRegistryAvailability() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let repro = root.appendingPathComponent("tools/macos/repro-native.sh")
        let wine = root.appendingPathComponent("target/wine-cx/bin/wine")
        let dll = root.appendingPathComponent("target/metal/x86_64-windows/winmac_metal.dll")
        let dylib = root.appendingPathComponent("target/metal/arm64-unix/winmac_metal.dylib")
        for url in [repro, wine, dll, dylib] {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: Data()))
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: repro.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wine.path)
        try "[workspace.package]\nversion = \"0.1.18\"\n".write(
            to: root.appendingPathComponent("Cargo.toml"),
            atomically: true,
            encoding: .utf8
        )

        let detected = try XCTUnwrap(WinMacInstallation.detect(at: [root]))
        XCTAssertEqual(detected.version, "0.1.18")
        XCTAssertEqual(detected.reproScriptURL, repro)

        let runtimeEntries = RuntimeBackendRegistry().discover(crossOver: nil, winMac: detected)
        let winMacRuntime = runtimeEntries.first { $0.id == .winMacMetal }
        XCTAssertEqual(winMacRuntime?.status, .available(version: "0.1.18"))
        XCTAssertTrue(winMacRuntime?.capabilities.contains("native-metal") == true)

        let graphicsEntries = GraphicsBackendRegistry().discover(
            crossOverAvailable: false,
            dxmtNativeBuildPresent: false,
            winMacAvailable: true
        )
        let winMacGfx = graphicsEntries.first { $0.id == .winMacMetal }
        XCTAssertEqual(winMacGfx?.status, .available)
        XCTAssertEqual(winMacGfx?.selectable, true)
        XCTAssertEqual(winMacGfx?.frameGenerationEnabledByDefault, false)
    }

    func testWinMacLaunchEnvironmentUsesMetalAndKeepsFrameGenOff() {
        let profile = AppProfile(
            name: "Sample Title",
            executablePath: "/Volumes/downloads/Sample Game/game_scarlett_master.exe",
            bottleName: "gg-winmac",
            backend: .winMacMetal
        )
        let env = LaunchBroker.winMacLaunchEnvironment(
            for: profile,
            baseEnvironment: [:],
            extraValues: ["WINMAC_DRAW_SCALE": "1.0", "UNRELATED_VAR": "ignored"]
        )
        XCTAssertEqual(env["WINMAC_GPU"], "metal")
        XCTAssertEqual(env["WINMAC_GAME_DIR"], "Z:\\Volumes\\downloads\\Sample Game")
        XCTAssertEqual(env["WINMAC_METALFX_FG"], "0")
        XCTAssertEqual(env["WINMAC_DRAW_SCALE"], "1.0")
        XCTAssertNil(env["UNRELATED_VAR"])
    }

    func testLegacyProfileWithoutBackendDecodesAsCrossOver() throws {
        let json = """
        [{"id":"00000000-0000-0000-0000-000000000001","name":"Legacy","executablePath":"/tmp/a.exe","bottleName":"gg-1","createdAt":"2026-12-29T00:00:00Z"}]
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode([AppProfile].self, from: Data(json.utf8))
        XCTAssertEqual(decoded.first?.backend, .crossover)
    }

}
