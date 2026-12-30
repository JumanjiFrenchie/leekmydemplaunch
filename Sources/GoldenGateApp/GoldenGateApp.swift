import AppKit
import SwiftUI
import UniformTypeIdentifiers
import GoldenGateCore

@main
struct GoldenGateApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .defaultSize(width: 1000, height: 780)
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var profiles: [AppProfile]
    @Published var selectedProfileID: UUID?
    @Published private(set) var crossOver: CrossOverInstallation?
    @Published private(set) var winMac: WinMacInstallation?
    @Published private(set) var winMacSaved: WinMacSavedSettings?
    @Published private(set) var backends: [RuntimeBackendDescriptor]
    @Published private(set) var graphicsBackends: [GraphicsBackendDescriptor]
    @Published var statusMessage: String
    @Published private(set) var isBusy = false
    @Published private(set) var lastLogURL: URL?
    @Published private(set) var lastLogProfileID: UUID?

    let broker = LaunchBroker()
    private let store = ProfileStore()

    init() {
        var loadedProfiles = store.load()
        let detectedCrossOver = CrossOverInstallation.detect()
        let detectedWinMac = WinMacInstallation.detect()
        let savedWinMac = WinMacSavedSettings.loadFromWinMacLauncherDefaults()

        // Auto-import the saved WinMac title by reference (read-only) if not already in profiles.
        if let savedWinMac,
           !loadedProfiles.contains(where: { $0.executablePath == savedWinMac.exePath }) {
            let folderName = URL(fileURLWithPath: savedWinMac.folderPath).lastPathComponent
            let title = folderName.isEmpty ? "WinMac Title" : folderName
            let profile = AppProfile(
                name: title,
                executablePath: savedWinMac.exePath,
                bottleName: "gg-winmac",
                backend: .winMacMetal
            )
            loadedProfiles.append(profile)
            try? store.save(loadedProfiles)
        }

        profiles = loadedProfiles
        selectedProfileID = loadedProfiles.first?.id
        crossOver = detectedCrossOver
        winMac = detectedWinMac
        winMacSaved = savedWinMac
        backends = RuntimeBackendRegistry().discover(crossOver: detectedCrossOver, winMac: detectedWinMac)
        graphicsBackends = GraphicsBackendRegistry().discover(
            crossOverAvailable: detectedCrossOver != nil,
            dxmtNativeBuildPresent: Self.dxmtNativeBuildPresent,
            winMacAvailable: detectedWinMac != nil
        )
        if detectedWinMac != nil && detectedCrossOver != nil {
            statusMessage = "Ready. Connected to WinMac \(detectedWinMac!.version) (Metal) and CrossOver \(detectedCrossOver!.version)."
        } else if let detectedWinMac {
            statusMessage = "Ready. Connected to WinMac \(detectedWinMac.version) (Metal)."
        } else if detectedCrossOver != nil {
            statusMessage = "Ready. GoldenGate manages its own private bottles."
        } else {
            statusMessage = "No runtime detected. Install CrossOver or build WinMac under ~/GoldenGate/source/winmac."
        }
    }

    var selectedProfile: AppProfile? {
        profiles.first { $0.id == selectedProfileID }
    }

    func addApplication(at url: URL, backend: RuntimeBackendID = .crossover) {
        let displayName = url.deletingPathExtension().lastPathComponent
        let suffix = String(UUID().uuidString.prefix(8)).lowercased()
        let isScarlett = displayName.lowercased().contains("scarlett")
        let chosenBackend = isScarlett && winMac != nil ? .winMacMetal : backend
        let profile = AppProfile(
            name: displayName.isEmpty ? "Windows App" : displayName,
            executablePath: url.path,
            bottleName: "gg-\(suffix)",
            backend: chosenBackend
        )
        profiles.append(profile)
        selectedProfileID = profile.id
        persist()
        statusMessage = chosenBackend == .winMacMetal
            ? "Added \(profile.name) with WinMac Metal runtime."
            : "Added \(profile.name). Create its isolated bottle before launching."
    }

    func setBackend(_ backend: RuntimeBackendID, for profileID: UUID) {
        guard let idx = profiles.firstIndex(where: { $0.id == profileID }) else { return }
        profiles[idx].backend = backend
        persist()
        statusMessage = "Switched \(profiles[idx].name) to \(backend == .winMacMetal ? "WinMac Metal" : "CrossOver")."
    }

    func setWinMacPreset(_ preset: WinMacLaunchPreset, for profileID: UUID) {
        guard let idx = profiles.firstIndex(where: { $0.id == profileID }) else { return }
        profiles[idx].winMacPreset = preset
        persist()
    }

    func canLaunch(_ profile: AppProfile) -> Bool {
        switch profile.backend {
        case .winMacMetal:
            return winMac != nil
        default:
            return crossOver != nil && bottleIsReady(for: profile)
        }
    }

    func bottleIsReady(for profile: AppProfile) -> Bool {
        let driveC = broker.bottleRootURL
            .appendingPathComponent(profile.bottleName, isDirectory: true)
            .appendingPathComponent("drive_c", isDirectory: true)
        return FileManager.default.fileExists(atPath: driveC.path)
    }

    private static var dxmtNativeBuildPresent: Bool {
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("GoldenGate/source/dxmt/build-native-arm64/src", isDirectory: true)
        return FileManager.default.fileExists(atPath: root.appendingPathComponent("d3d11/d3d11.dylib").path)
            && FileManager.default.fileExists(atPath: root.appendingPathComponent("dxgi/dxgi.dylib").path)
    }

    func refreshBackend() {
        crossOver = CrossOverInstallation.detect()
        winMac = WinMacInstallation.detect()
        winMacSaved = WinMacSavedSettings.loadFromWinMacLauncherDefaults()
        backends = RuntimeBackendRegistry().discover(crossOver: crossOver, winMac: winMac)
        graphicsBackends = GraphicsBackendRegistry().discover(
            crossOverAvailable: crossOver != nil,
            dxmtNativeBuildPresent: Self.dxmtNativeBuildPresent,
            winMacAvailable: winMac != nil
        )
        let parts = [
            winMac.map { "WinMac \($0.version)" },
            crossOver.map { "CrossOver \($0.version)" }
        ].compactMap { $0 }
        statusMessage = parts.isEmpty ? "No runtimes detected." : "Detected: " + parts.joined(separator: " · ")
    }

    func createBottleForSelection() {
        guard let profile = selectedProfile, let installation = crossOver else {
            statusMessage = "Select an app and make sure CrossOver is installed."
            return
        }
        guard !bottleIsReady(for: profile) else {
            statusMessage = "This app already has an isolated bottle."
            return
        }

        isBusy = true
        statusMessage = "Creating a private Windows 11 bottle for \(profile.name)…"
        let broker = self.broker
        let work = Task.detached(priority: .userInitiated) {
            try broker.createBottle(for: profile, using: installation)
        }
        Task {
            do {
                _ = try await work.value
                statusMessage = "Isolated bottle ready for \(profile.name)."
            } catch {
                statusMessage = error.localizedDescription
            }
            isBusy = false
        }
    }

    func launchSelection() {
        guard let profile = selectedProfile else {
            statusMessage = "Select an app first."
            return
        }

        if profile.backend == .winMacMetal {
            guard let installation = winMac else {
                statusMessage = "WinMac runtime not detected under ~/GoldenGate/source/winmac."
                return
            }
            isBusy = true
            statusMessage = "Launching \(profile.name) via WinMac Metal bridge…"
            let broker = self.broker
            let extraValues = (winMacSaved?.exePath == profile.executablePath) ? (winMacSaved?.values ?? [:]) : [:]
            let work = Task.detached(priority: .userInitiated) {
                try broker.launchWinMac(profile: profile, using: installation, extraValues: extraValues)
            }
            Task {
                do {
                    let logURL = try await work.value
                    lastLogURL = logURL
                    lastLogProfileID = profile.id
                    statusMessage = "Launched \(profile.name) via WinMac Metal. Log: \(logURL.lastPathComponent)"
                } catch {
                    statusMessage = error.localizedDescription
                }
                isBusy = false
            }
            return
        }

        guard let installation = crossOver else {
            statusMessage = "Select an app and make sure CrossOver is installed."
            return
        }
        guard bottleIsReady(for: profile) else {
            statusMessage = "Create this app's isolated bottle first."
            return
        }

        isBusy = true
        statusMessage = "Starting \(profile.name)…"
        let broker = self.broker
        let work = Task.detached(priority: .userInitiated) {
            try broker.launch(profile: profile, using: installation)
        }
        Task {
            do {
                _ = try await work.value
                statusMessage = "Launch request sent for \(profile.name)."
            } catch {
                statusMessage = error.localizedDescription
            }
            isBusy = false
        }
    }

    private func persist() {
        do {
            try store.save(profiles)
        } catch {
            statusMessage = "Could not save profiles: \(error.localizedDescription)"
        }
    }
}

struct ContentView: View {
    @StateObject private var model = AppModel()
    @State private var showTelemetry = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                sidebar
                Divider()
                detail
            }
        }
        .frame(minWidth: 820, minHeight: 700)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $showTelemetry) {
            if let url = model.lastLogURL {
                FrameTelemetryView(url: url)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "shippingbox.fill")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text("GoldenGate")
                    .font(.system(size: 24, weight: .bold))
                Text("A local-first launcher for your Windows apps")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 12) {
                    if let winMac = model.winMac {
                        Label("WinMac \(winMac.version)", systemImage: "bolt.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Label("WinMac not found", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    if let crossOver = model.crossOver {
                        Label("CrossOver \(crossOver.version)", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Label("CrossOver not found", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
                Button("Refresh") { model.refreshBackend() }
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
        .padding(22)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("YOUR APPS")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(model.profiles.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }

            if model.profiles.isEmpty {
                Spacer()
                ContentUnavailableView(
                    "No apps yet",
                    systemImage: "square.stack.3d.up",
                    description: Text("Add a Windows .exe to create its own private bottle.")
                )
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(model.profiles) { profile in
                            Button {
                                model.selectedProfileID = profile.id
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "app")
                                        .font(.title3)
                                        .foregroundStyle(.secondary)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(profile.name)
                                            .font(.body.weight(.medium))
                                            .lineLimit(1)
                                        Text(profile.backend == .winMacMetal
                                             ? "WinMac Metal"
                                             : (model.bottleIsReady(for: profile) ? "Bottle ready" : "Bottle not created"))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                    if model.selectedProfileID == profile.id {
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.tint)
                                    }
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    model.selectedProfileID == profile.id
                                        ? Color.accentColor.opacity(0.12)
                                        : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 9)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Button(action: addApplication) {
                Label("Add Windows app…", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(16)
        .frame(width: 270)
    }

    @ViewBuilder
    private var detail: some View {
        if let profile = model.selectedProfile {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(profile.name)
                        .font(.system(size: 28, weight: .bold))
                    Text(profile.executablePath)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                Divider()

                VStack(alignment: .leading, spacing: 12) {
                    Label("Runtime", systemImage: "cpu")
                        .font(.headline)
                    ForEach(model.backends, id: \.id) { backend in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(backend.displayName)
                                Text(backend.role)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(backendStatusText(backend.status))
                                .font(.caption)
                                .foregroundStyle(backendStatusColor(backend.status))
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: 220, alignment: .trailing)
                        }
                    }
                    Divider()
                    Label("Graphics adapters", systemImage: "display")
                        .font(.headline)
                    ForEach(model.graphicsBackends, id: \.id) { graphics in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(graphics.displayName)
                                Text(graphics.apiCoverage)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(graphicsStatusText(graphics.status))
                                .font(.caption)
                                .foregroundStyle(graphicsStatusColor(graphics.status))
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: 250, alignment: .trailing)
                        }
                    }
                    HStack {
                        Text("Active backend")
                        Spacer()
                        Picker("Backend", selection: Binding(
                            get: { profile.backend },
                            set: { model.setBackend($0, for: profile.id) }
                        )) {
                            Text("WinMac Metal").tag(RuntimeBackendID.winMacMetal)
                            Text("CrossOver").tag(RuntimeBackendID.crossover)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 240)
                    }
                    HStack {
                        Text("Active graphics selection")
                        Spacer()
                        Text(profile.backend == .winMacMetal
                             ? "WinMac Metal bridge · Frame generation OFF"
                             : "CrossOver automatic · Frame generation OFF")
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                    if profile.backend == .winMacMetal {
                        Picker("WinMac preset", selection: Binding(
                            get: { profile.winMacPreset },
                            set: { model.setWinMacPreset($0, for: profile.id) }
                        )) {
                            ForEach(WinMacLaunchPreset.allCases, id: \.self) { preset in
                                Text(preset.title).tag(preset)
                            }
                        }
                        .pickerStyle(.menu)
                        HStack(alignment: .top) {
                            Text("WinMac engine")
                            Spacer()
                            Text(model.winMac?.rootURL.path ?? "Not detected")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .textSelection(.enabled)
                        }
                    } else {
                        HStack {
                            Text("Private bottle")
                            Spacer()
                            Text(profile.bottleName)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        HStack(alignment: .top) {
                            Text("Bottle location")
                            Spacer()
                            Text(model.broker.bottleRootURL.path)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .textSelection(.enabled)
                        }
                    }
                }

                Divider()

                HStack(spacing: 12) {
                    if profile.backend != .winMacMetal {
                        Button {
                            model.createBottleForSelection()
                        } label: {
                            Label("Create isolated bottle", systemImage: "shippingbox")
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.isBusy || model.crossOver == nil || model.bottleIsReady(for: profile))
                    }

                    Button {
                        model.launchSelection()
                    } label: {
                        Label(profile.backend == .winMacMetal ? "Launch with WinMac" : "Launch", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isBusy || !model.canLaunch(profile))

                    if profile.backend == .winMacMetal, model.lastLogProfileID == profile.id, model.lastLogURL != nil {
                        Button("Live telemetry") { showTelemetry = true }
                            .buttonStyle(.bordered)
                    }
                }

                Text(model.statusMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                Spacer()

                Label(
                    "GoldenGate creates private bottles in its own Application Support folder. Existing CrossOver bottles are not used or modified.",
                    systemImage: "lock.shield"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(26)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ContentUnavailableView(
                "Select an app",
                systemImage: "rectangle.stack",
                description: Text("Add a Windows executable to get started.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func backendStatusText(_ status: RuntimeBackendStatus) -> String {
        switch status {
        case .available(let version): return "Available · \(version)"
        case .unavailable(let reason): return "Unavailable · \(reason)"
        case .experimental(let reason): return "Experimental · \(reason)"
        }
    }

    private func backendStatusColor(_ status: RuntimeBackendStatus) -> Color {
        switch status {
        case .available: return .green
        case .unavailable: return .secondary
        case .experimental: return .orange
        }
    }

    private func graphicsStatusText(_ status: GraphicsBackendStatus) -> String {
        switch status {
        case .available: return "Available"
        case .unavailable(let reason): return "Unavailable · \(reason)"
        case .experimental(let reason): return "Experimental · \(reason)"
        }
    }

    private func graphicsStatusColor(_ status: GraphicsBackendStatus) -> Color {
        switch status {
        case .available: return .green
        case .unavailable: return .secondary
        case .experimental: return .orange
        }
    }

    private func addApplication() {
        let panel = NSOpenPanel()
        panel.title = "Choose a Windows application"
        panel.message = "GoldenGate stores the executable path and creates a separate CrossOver bottle for this app."
        panel.allowedContentTypes = [UTType(filenameExtension: "exe") ?? .data]
        panel.allowsOtherFileTypes = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            model.addApplication(at: url)
        }
    }
}
