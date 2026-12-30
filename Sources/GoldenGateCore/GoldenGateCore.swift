import Foundation

public enum WinMacLaunchPreset: String, Codable, CaseIterable, Sendable {
    case saved
    case metalBalanced

    public var title: String {
        switch self {
        case .saved: return "Saved WinMac settings"
        case .metalBalanced: return "Metal balanced · 58%"
        }
    }

    public var defaults: [String: String] {
        switch self {
        case .saved: return [:]
        case .metalBalanced:
            return [
                "WINMAC_UPSCALER_MODE": "58%",
                "WINMAC_FIDELITYFX_METALFX": "temporal",
                "WINMAC_METAL_RETINA": "0",
                "WINMAC_METALFX_FG": "0",
                "WINMAC_WAIT_FOR_CULL": "1",
                "WINMAC_DRAW_SCALE": "1.0",
                "WINMAC_FSR4": "0"
            ]
        }
    }
}

public struct AppProfile: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var executablePath: String
    public var bottleName: String
    public var backend: RuntimeBackendID
    public var winMacPreset: WinMacLaunchPreset
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        executablePath: String,
        bottleName: String,
        backend: RuntimeBackendID = .crossover,
        winMacPreset: WinMacLaunchPreset? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.executablePath = executablePath
        self.bottleName = bottleName
        self.backend = backend
        self.winMacPreset = winMacPreset ?? (backend == .winMacMetal ? .metalBalanced : .saved)
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, executablePath, bottleName, backend, winMacPreset, createdAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.executablePath = try container.decode(String.self, forKey: .executablePath)
        self.bottleName = try container.decode(String.self, forKey: .bottleName)
        self.backend = try container.decodeIfPresent(RuntimeBackendID.self, forKey: .backend) ?? .crossover
        self.winMacPreset = try container.decodeIfPresent(WinMacLaunchPreset.self, forKey: .winMacPreset)
            ?? (self.backend == .winMacMetal ? .metalBalanced : .saved)
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
    }
}

public struct CommandResult: Equatable, Sendable {
    public let exitCode: Int32
    public let output: String
}

public enum GoldenGateError: LocalizedError {
    case backendUnavailable
    case invalidBottleName(String)
    case bottleAlreadyExists(String)
    case bottleNotFound(String)
    case executableNotFound(String)
    case bottleCreationIncomplete(String)
    case winMacUnavailable(String)
    case invalidGameLocation(String)
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .backendUnavailable:
            return "CrossOver was not found. Install a licensed CrossOver copy to enable this runtime."
        case .invalidBottleName(let name):
            return "The managed bottle name is invalid: \(name)"
        case .bottleAlreadyExists(let name):
            return "GoldenGate bottle '\(name)' already exists."
        case .bottleNotFound(let name):
            return "GoldenGate bottle '\(name)' has not been created yet."
        case .executableNotFound(let path):
            return "The Windows executable could not be found: \(path)"
        case .bottleCreationIncomplete(let path):
            return "CrossOver returned success, but the isolated bottle is incomplete: \(path)"
        case .winMacUnavailable(let details):
            return "WinMac runtime is not ready: \(details)"
        case .invalidGameLocation(let path):
            return "Keep game files outside the WinMac source folder: \(path)"
        case .commandFailed(let details):
            return details.isEmpty ? "The runtime command failed." : details
        }
    }
}

public struct CrossOverInstallation: Equatable, Sendable {
    public let appURL: URL
    public let version: String
    public let wineURL: URL
    public let bottleToolURL: URL

    public static func detect(fileManager: FileManager = .default) -> CrossOverInstallation? {
        let home = fileManager.homeDirectoryForCurrentUser
        let candidates = [
            URL(fileURLWithPath: "/Applications/CrossOver.app"),
            URL(fileURLWithPath: "/Applications/CrossOver Preview.app"),
            home.appendingPathComponent("Applications/CrossOver.app"),
            home.appendingPathComponent("Applications/CrossOver Preview.app")
        ]
        return detect(at: candidates, fileManager: fileManager)
    }

    public static func detect(
        at candidates: [URL],
        fileManager: FileManager = .default
    ) -> CrossOverInstallation? {
        for appURL in candidates {
            let hosted = appURL
                .appendingPathComponent("Contents/SharedSupport/CrossOver", isDirectory: true)
                .appendingPathComponent("CrossOver-Hosted Application", isDirectory: true)
            let wineURL = hosted.appendingPathComponent("wine")
            let bottleToolURL = hosted.appendingPathComponent("cxbottle")

            guard fileManager.isExecutableFile(atPath: wineURL.path),
                  fileManager.isExecutableFile(atPath: bottleToolURL.path) else {
                continue
            }

            let infoURL = appURL.appendingPathComponent("Contents/Info.plist")
            let version = bundleVersion(at: infoURL) ?? "Unknown"
            return CrossOverInstallation(
                appURL: appURL,
                version: version,
                wineURL: wineURL,
                bottleToolURL: bottleToolURL
            )
        }
        return nil
    }

    private static func bundleVersion(at infoURL: URL) -> String? {
        guard let data = try? Data(contentsOf: infoURL),
              let object = try? PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
              ) as? [String: Any] else {
            return nil
        }
        return object["CFBundleShortVersionString"] as? String
    }
}

public struct WinMacInstallation: Equatable, Sendable {
    public let rootURL: URL
    public let version: String
    public let reproScriptURL: URL
    public let wineURL: URL
    public let metalBridgeDLLURL: URL
    public let metalBridgeDylibURL: URL
    public let winmacCLIURL: URL?

    public static func detect(fileManager: FileManager = .default) -> WinMacInstallation? {
        let home = fileManager.homeDirectoryForCurrentUser
        var candidates: [URL] = []
        if let envRoot = ProcessInfo.processInfo.environment["WINMAC_ROOT"], !envRoot.isEmpty {
            candidates.append(URL(fileURLWithPath: envRoot, isDirectory: true))
        }
        candidates.append(home.appendingPathComponent("GoldenGate/source/winmac", isDirectory: true))
        return detect(at: candidates, fileManager: fileManager)
    }

    public static func detect(
        at candidates: [URL],
        fileManager: FileManager = .default
    ) -> WinMacInstallation? {
        for rootURL in candidates {
            let reproScriptURL = rootURL.appendingPathComponent("tools/macos/repro-native.sh")
            let wineURL = rootURL.appendingPathComponent("target/wine-cx/bin/wine")
            let metalDLL = rootURL.appendingPathComponent("target/metal/x86_64-windows/winmac_metal.dll")
            let dylibCandidates = [
                rootURL.appendingPathComponent("target/metal/arm64-unix/winmac_metal.dylib"),
                rootURL.appendingPathComponent("target/metal-arm64/arm64-unix/winmac_metal.dylib")
            ]
            guard fileManager.isExecutableFile(atPath: reproScriptURL.path),
                  fileManager.isExecutableFile(atPath: wineURL.path),
                  fileManager.fileExists(atPath: metalDLL.path),
                  let metalDylib = dylibCandidates.first(where: { fileManager.fileExists(atPath: $0.path) }) else {
                continue
            }

            let cliCandidate = rootURL.appendingPathComponent("target/release/winmac")
            let winmacCLIURL = fileManager.isExecutableFile(atPath: cliCandidate.path) ? cliCandidate : nil
            let version = cargoVersion(at: rootURL.appendingPathComponent("Cargo.toml")) ?? "0.1"
            return WinMacInstallation(
                rootURL: rootURL,
                version: version,
                reproScriptURL: reproScriptURL,
                wineURL: wineURL,
                metalBridgeDLLURL: metalDLL,
                metalBridgeDylibURL: metalDylib,
                winmacCLIURL: winmacCLIURL
            )
        }
        return nil
    }

    private static func cargoVersion(at cargoTomlURL: URL) -> String? {
        guard let text = try? String(contentsOf: cargoTomlURL, encoding: .utf8) else { return nil }
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("version = \""), trimmed.hasSuffix("\"") {
                return String(trimmed.dropFirst("version = \"".count).dropLast())
            }
        }
        return nil
    }
}

public struct WinMacSavedSettings: Equatable, Sendable {
    public let exePath: String
    public let folderPath: String
    public let values: [String: String]

    public init(exePath: String, folderPath: String, values: [String: String] = [:]) {
        self.exePath = exePath
        self.folderPath = folderPath
        self.values = values
    }

    public static func loadFromWinMacLauncherDefaults(fileManager: FileManager = .default) -> WinMacSavedSettings? {
        let plistURL = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/com.sahib453.winmac.launcher.plist")
        return load(fromPlistAt: plistURL)
    }

    public static func load(fromPlistAt plistURL: URL) -> WinMacSavedSettings? {
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let settingsBlob = plist["settings"] as? Data,
              let json = try? JSONSerialization.jsonObject(with: settingsBlob) as? [String: Any],
              let exe = json["exe"] as? String, !exe.isEmpty else {
            return nil
        }
        let folder = (json["folder"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? URL(fileURLWithPath: exe).deletingLastPathComponent().path
        let values = json["values"] as? [String: String] ?? [:]
        return WinMacSavedSettings(exePath: exe, folderPath: folder, values: values)
    }
}

public struct LaunchBroker: Sendable {
    public let applicationSupportURL: URL

    public init(applicationSupportURL: URL? = nil) {
        if let applicationSupportURL {
            self.applicationSupportURL = applicationSupportURL
        } else {
            let base = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
            self.applicationSupportURL = base.appendingPathComponent("GoldenGate", isDirectory: true)
        }
    }

    public var bottleRootURL: URL {
        applicationSupportURL.appendingPathComponent("Bottles", isDirectory: true)
    }

    public func bottleURL(named name: String) throws -> URL {
        guard Self.isValidBottleName(name) else {
            throw GoldenGateError.invalidBottleName(name)
        }
        return bottleRootURL.appendingPathComponent(name, isDirectory: true)
    }

    public static func isValidBottleName(_ name: String) -> Bool {
        guard !name.isEmpty, name != "default", name.count <= 64 else { return false }
        return name.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil
    }

    public static func createBottleArguments(for profile: AppProfile) -> [String] {
        [
            "--bottle", profile.bottleName,
            "--create",
            "--template", "win11_64",
            "--description", "GoldenGate: \(profile.name)"
        ]
    }

    public static func launchArguments(for profile: AppProfile) -> [String] {
        [
            "--bottle", profile.bottleName,
            "--start", profile.executablePath,
            "--no-update",
            "--no-wait"
        ]
    }

    @discardableResult
    public func createBottle(
        for profile: AppProfile,
        using installation: CrossOverInstallation
    ) throws -> CommandResult {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: bottleRootURL, withIntermediateDirectories: true)

        let destination = try bottleURL(named: profile.bottleName)
        guard !fileManager.fileExists(atPath: destination.path) else {
            throw GoldenGateError.bottleAlreadyExists(profile.bottleName)
        }

        var environment = ProcessInfo.processInfo.environment
        environment["CX_BOTTLE_PATH"] = bottleRootURL.path

        let result = try run(
            executable: installation.bottleToolURL,
            arguments: Self.createBottleArguments(for: profile),
            environment: environment
        )
        guard result.exitCode == 0 else {
            throw GoldenGateError.commandFailed(result.output)
        }

        let driveC = destination.appendingPathComponent("drive_c", isDirectory: true)
        guard fileManager.fileExists(atPath: driveC.path) else {
            throw GoldenGateError.bottleCreationIncomplete(destination.path)
        }
        return result
    }

    @discardableResult
    public func launch(
        profile: AppProfile,
        using installation: CrossOverInstallation
    ) throws -> CommandResult {
        let fileManager = FileManager.default
        guard fileManager.isReadableFile(atPath: profile.executablePath) else {
            throw GoldenGateError.executableNotFound(profile.executablePath)
        }

        let destination = try bottleURL(named: profile.bottleName)
        let driveC = destination.appendingPathComponent("drive_c", isDirectory: true)
        guard fileManager.fileExists(atPath: driveC.path) else {
            throw GoldenGateError.bottleNotFound(profile.bottleName)
        }

        var environment = ProcessInfo.processInfo.environment
        environment["CX_BOTTLE_PATH"] = bottleRootURL.path

        let result = try run(
            executable: installation.wineURL,
            arguments: Self.launchArguments(for: profile),
            environment: environment,
            captureOutput: false
        )
        guard result.exitCode == 0 else {
            throw GoldenGateError.commandFailed(result.output)
        }
        return result
    }

    public static func winMacLaunchArguments(for profile: AppProfile) -> [String] {
        [profile.executablePath]
    }

    public static func winMacLaunchEnvironment(
        for profile: AppProfile,
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        extraValues: [String: String] = [:]
    ) -> [String: String] {
        var env = baseEnvironment
        // Frame telemetry is emitted at INFO. A generic RUST_LOG=warn must
        // not silently suppress WinMac's frame summaries.
        if env["WINMAC_LOG"] == nil {
            env["WINMAC_LOG"] = "info"
        }
        let folderPath = URL(fileURLWithPath: profile.executablePath).deletingLastPathComponent().path
        env["WINMAC_GPU"] = "metal"
        env["WINMAC_GAME_DIR"] = "Z:" + folderPath.replacingOccurrences(of: "/", with: "\\")
        // Presets fill gaps only. Explicit environment and saved settings win.
        for (key, value) in profile.winMacPreset.defaults where env[key] == nil {
            env[key] = value
        }
        // Keep frame generation OFF by default unless explicitly opted in.
        if env["WINMAC_METALFX_FG"] == nil {
            env["WINMAC_METALFX_FG"] = "0"
        }
        for (k, v) in extraValues where k.hasPrefix("WINMAC_") || k == "RAYS" || k == "RAYS_PLUS" || k == "WINEMSYNC" {
            env[k] = v
        }
        return env
    }

    /// Launches a title through the local WinMac native Metal runtime asynchronously, writing logs to `logURL`.
    /// Original game files are never copied or modified.
    @discardableResult
    public func launchWinMac(
        profile: AppProfile,
        using installation: WinMacInstallation,
        extraValues: [String: String] = [:],
        logURL: URL? = nil
    ) throws -> URL {
        let fileManager = FileManager.default
        guard fileManager.isReadableFile(atPath: profile.executablePath) else {
            throw GoldenGateError.executableNotFound(profile.executablePath)
        }

        let resolvedRoot = installation.rootURL.resolvingSymlinksInPath().path.lowercased()
        let resolvedExe = URL(fileURLWithPath: profile.executablePath).resolvingSymlinksInPath().path.lowercased()
        if resolvedExe == resolvedRoot || resolvedExe.hasPrefix(resolvedRoot + "/") {
            throw GoldenGateError.invalidGameLocation(profile.executablePath)
        }

        let targetLogURL: URL
        if let logURL {
            targetLogURL = logURL
        } else {
            let logsDir = installation.rootURL.appendingPathComponent("bench-logs", isDirectory: true)
            try fileManager.createDirectory(at: logsDir, withIntermediateDirectories: true)
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            targetLogURL = logsDir.appendingPathComponent("goldengate-winmac-\(stamp).log")
        }

        fileManager.createFile(atPath: targetLogURL.path, contents: nil)
        let logHandle = try FileHandle(forWritingTo: targetLogURL)

        let process = Process()
        process.currentDirectoryURL = installation.rootURL
        process.executableURL = installation.reproScriptURL
        process.arguments = Self.winMacLaunchArguments(for: profile)
        process.environment = Self.winMacLaunchEnvironment(for: profile, extraValues: extraValues)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = logHandle
        process.standardError = logHandle
        try process.run()
        try? logHandle.close()
        return targetLogURL
    }

    private func run(
        executable: URL,
        arguments: [String],
        environment: [String: String],
        captureOutput: Bool = true
    ) throws -> CommandResult {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment

        if captureOutput {
            let outputPipe = Pipe()
            process.standardOutput = outputPipe
            process.standardError = outputPipe
            try process.run()
            let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return CommandResult(
                exitCode: process.terminationStatus,
                output: String(decoding: outputData, as: UTF8.self)
            )
        }

        // The launched Windows process inherits stdio. Do not attach a pipe here:
        // the child can keep it open after the CrossOver wrapper exits.
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return CommandResult(exitCode: process.terminationStatus, output: "")
    }
}

public struct ProfileStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
            self.fileURL = base
                .appendingPathComponent("GoldenGate", isDirectory: true)
                .appendingPathComponent("profiles.json")
        }
    }

    public func load() -> [AppProfile] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([AppProfile].self, from: data)) ?? []
    }

    public func save(_ profiles: [AppProfile]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(profiles)
        try data.write(to: fileURL, options: .atomic)
    }
}


public enum RuntimeBackendID: String, Codable, CaseIterable, Sendable {
    case crossover
    case wineRosetta = "wine-rosetta"
    case crossArchARM64 = "crossarch-arm64"
    case dxmt
    case d3dMetal = "d3dmetal"
    case winMacMetal = "winmac-metal"
}

public enum RuntimeBackendStatus: Equatable, Sendable {
    case available(version: String)
    case unavailable(reason: String)
    case experimental(reason: String)
}

public struct RuntimeBackendDescriptor: Equatable, Sendable {
    public let id: RuntimeBackendID
    public let displayName: String
    public let role: String
    public let status: RuntimeBackendStatus
    public let capabilities: Set<String>

    public init(
        id: RuntimeBackendID,
        displayName: String,
        role: String,
        status: RuntimeBackendStatus,
        capabilities: Set<String> = []
    ) {
        self.id = id
        self.displayName = displayName
        self.role = role
        self.status = status
        self.capabilities = capabilities
    }
}

/// Describes detected backends without implying that unvalidated adapters can launch apps.
/// Only the CrossOver adapter is currently connected to LaunchBroker.
public struct RuntimeBackendRegistry: Sendable {
    public init() {}

    public func discover(
        crossOver: CrossOverInstallation? = CrossOverInstallation.detect(),
        winMac: WinMacInstallation? = nil
    ) -> [RuntimeBackendDescriptor] {
        [
            RuntimeBackendDescriptor(
                id: .crossover,
                displayName: "CrossOver",
                role: "Windows runtime",
                status: crossOver.map { .available(version: $0.version) }
                    ?? .unavailable(reason: "Install a licensed CrossOver copy."),
                capabilities: crossOver == nil ? [] : ["x86-windows", "x64-windows", "isolated-bottles"]
            ),
            RuntimeBackendDescriptor(
                id: .wineRosetta,
                displayName: "Standalone Wine (Rosetta)",
                role: "Windows runtime",
                status: .unavailable(reason: "Prefix initialization and app launch have not passed validation.")
            ),
            RuntimeBackendDescriptor(
                id: .crossArchARM64,
                displayName: "CrossArch / ARM64EC",
                role: "CPU compatibility",
                status: .unavailable(reason: "Requires a validated, owner-configured Apple toolchain and entitlement path.")
            ),
            RuntimeBackendDescriptor(
                id: .dxmt,
                displayName: "DXMT",
                role: "D3D10/11 graphics translation",
                status: .experimental(reason: "Build artifacts exist; sample rendering and correctness are not yet verified.")
            ),
            RuntimeBackendDescriptor(
                id: .d3dMetal,
                displayName: "D3DMetal / Game Porting Toolkit",
                role: "Graphics translation",
                status: .unavailable(reason: "Requires an owner-supplied, legally obtained toolkit installation.")
            ),
            RuntimeBackendDescriptor(
                id: .winMacMetal,
                displayName: "WinMac Metal bridge",
                role: "Native Metal Xbox/Windows runtime",
                status: winMac.map { .available(version: $0.version) }
                    ?? .experimental(reason: "WinMac engine not detected under ~/GoldenGate/source/winmac."),
                capabilities: winMac == nil ? [] : ["xbox-series-pe", "native-metal", "x64-windows"]
            )
        ]
    }
}


public enum GraphicsBackendID: String, Codable, CaseIterable, Sendable {
    case crossoverAutomatic = "crossover-automatic"
    case dxmt
    case d3dMetal = "d3dmetal"
    case winMacMetal = "winmac-metal"
}

public enum GraphicsBackendStatus: Equatable, Sendable {
    case available
    case unavailable(reason: String)
    case experimental(reason: String)
}

public struct GraphicsBackendDescriptor: Equatable, Sendable {
    public let id: GraphicsBackendID
    public let displayName: String
    public let apiCoverage: String
    public let status: GraphicsBackendStatus
    public let selectable: Bool
    public let frameGenerationEnabledByDefault: Bool

    public init(
        id: GraphicsBackendID,
        displayName: String,
        apiCoverage: String,
        status: GraphicsBackendStatus,
        selectable: Bool,
        frameGenerationEnabledByDefault: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.apiCoverage = apiCoverage
        self.status = status
        self.selectable = selectable
        self.frameGenerationEnabledByDefault = frameGenerationEnabledByDefault
    }
}

/// Capability inventory only. A graphics backend is selectable only after its
/// complete runtime path and a real sample render have passed validation.
public struct GraphicsBackendRegistry: Sendable {
    public init() {}

    public func discover(
        crossOverAvailable: Bool,
        dxmtNativeBuildPresent: Bool,
        winMacAvailable: Bool = false
    ) -> [GraphicsBackendDescriptor] {
        [
            GraphicsBackendDescriptor(
                id: .crossoverAutomatic,
                displayName: "CrossOver automatic",
                apiCoverage: "CrossOver-managed Direct3D translation",
                status: crossOverAvailable ? .available : .unavailable(reason: "CrossOver runtime not detected."),
                selectable: crossOverAvailable
            ),
            GraphicsBackendDescriptor(
                id: .dxmt,
                displayName: "DXMT",
                apiCoverage: "Direct3D 10/11 → Metal",
                status: .experimental(reason: dxmtNativeBuildPresent
                    ? "Native ARM64 libraries detected; Wine PE/unixlib integration and D3D11 sample rendering are not yet verified."
                    : "DXMT build artifacts and D3D11 sample rendering are not yet verified."),
                selectable: false
            ),
            GraphicsBackendDescriptor(
                id: .d3dMetal,
                displayName: "D3DMetal / GPTK",
                apiCoverage: "Apple Game Porting Toolkit graphics path",
                status: .unavailable(reason: "No owner-supplied toolkit integration is configured."),
                selectable: false
            ),
            GraphicsBackendDescriptor(
                id: .winMacMetal,
                displayName: "WinMac Metal bridge",
                apiCoverage: "Direct3D 12.X / Xbox Series → Metal (WinMac)",
                status: winMacAvailable
                    ? .available
                    : .experimental(reason: "WinMac Metal bridge not detected."),
                selectable: winMacAvailable
            )
        ]
    }
}
