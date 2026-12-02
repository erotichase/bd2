import AppKit
import BD2Core
import SwiftUI
import UniformTypeIdentifiers

enum LauncherAction: String {
    case checking = "正在检查…", retry = "重试", launch = "启动游戏", resume = "返回游戏"
    case update = "更新", install = "安装", choose = "选择已有游戏…"
    case updating = "更新中…", installing = "安装中…", opening = "正在打开…"

    case preparingGame = "准备中…"
    var inProgress: Bool { self == .updating || self == .installing || self == .opening || self == .preparingGame }
    var changesPackage: Bool { self == .updating || self == .installing }
}

struct GamePreparationProgress: Equatable {
    enum Stage: String {
        case resources, shaders
        var title: String {
            self == .resources ? "下载并校验资源" : "转换并校验着色器"
        }
    }

    let stage: Stage
    let completed: Int
    let total: Int

    init?(line: String) {
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
        guard fields.count == 4, fields[0] == "BD2PROGRESS", let stage = Stage(rawValue: String(fields[1])),
              let completed = Int(fields[2]), let total = Int(fields[3]),
              completed >= 0, completed <= total else { return nil }
        self.stage = stage
        self.completed = completed
        self.total = total
    }

    var fraction: Double? { total > 0 ? Double(completed) / Double(total) : nil }
}

@MainActor
final class StarterModel: ObservableObject {
    @Published private(set) var release: GameRelease?
    @Published private(set) var game: NativeGame?
    @Published private(set) var nativeRelease: NativeRelease?
    @Published private(set) var lastOfficialBuild: String?
    @Published private(set) var checking = false
    @Published private(set) var operation: LauncherAction?
    var workingOnGame: Bool { operation != nil }
    @Published private(set) var gameRunning = false
    @Published private(set) var catalogError: String?
    @Published private(set) var nativeError: String?

    private var gameTask: Task<Void, Never>?
    @Published private(set) var preparationProgress: GamePreparationProgress?
    @Published private(set) var launchError: String?
    private var preparationProcess: Process?
    private let defaults = UserDefaults.standard
    private let updates = GameLibrary().root.appendingPathComponent("MacUpdates", isDirectory: true)
    private var gameURL: URL

    let supportsGame: Bool = {
        var supported: Int32 = 0
        var size = MemoryLayout.size(ofValue: supported)
        return sysctlbyname("hw.optional.arm64", &supported, &size, nil, 0) == 0 && supported != 0
    }()

    init() {
        gameURL = UserDefaults.standard.url(forKey: "nativeGameLocation") ??
            Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("BD2Game.app", isDirectory: true)
        lastOfficialBuild = UserDefaults.standard.string(forKey: "lastOfficialPCBuild")
        refreshLocal()
    }

    var officialBuild: String? { release?.version ?? lastOfficialBuild }
    var status: NativeLaunchStatus {
        NativeLaunchStatus.resolve(installed: game, available: nativeRelease, official: officialBuild)
    }
    var primaryAction: LauncherAction {
        if let operation { return operation }
        if launchError != nil, game != nil { return .retry }
        if gameRunning { return .resume }
        if checking { return .checking }
        if catalogError != nil { return .retry }
        switch status {
        case .update: return .update
        case .install: return .install
        default: return game == nil ? .choose : .launch
        }
    }

    func refreshLocal() {
        guard !workingOnGame else { return }
        var errors: [String] = []
        game = nil
        if FileManager.default.fileExists(atPath: gameURL.path) {
            do { game = try NativeGame.read(at: gameURL) }
            catch { errors.append(error.localizedDescription) }
        }
        do { nativeRelease = try NativeGameStore(updates: updates).available() }
        catch {
            nativeRelease = nil
            errors.append(error.localizedDescription)
        }
        nativeError = errors.isEmpty ? nil : errors.joined(separator: " ")
        updateRunning()
    }

    nonisolated private static func running(at url: URL) -> Bool {
        let target = url.resolvingSymlinksInPath().standardizedFileURL.path
        return NSRunningApplication.runningApplications(withBundleIdentifier: "local.bd2.game").contains {
            !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path == target
        }
    }

    func updateRunning() {
        gameRunning = game != nil && Self.running(at: gameURL)
    }

    func refresh() {
        refreshLocal()
        guard !checking, !workingOnGame else { return }
        checking = true
        catalogError = nil
        Task {
            defer { checking = false }
            do {
                let latest = try await GameCatalog.latest()
                release = latest
                lastOfficialBuild = latest.version
                defaults.set(latest.version, forKey: "lastOfficialPCBuild")
            }
            catch {
                release = nil
                catalogError = error.localizedDescription
            }
        }
    }

    func openLink(_ url: URL) {
        guard StarterLink.accepts(url) else {
            nativeError = "此链接不适用于独立 PC 渠道。"
            return
        }
        refresh()
        if game != nil && status != .update { runGameAction(gameRunning ? .resume : .launch) }
    }

    func performPrimaryAction() {
        let action = primaryAction
        switch action {
        case .retry:
            if launchError != nil, game != nil { runGameAction(gameRunning ? .resume : .launch) }
            else { refresh() }
        case .choose: chooseGame()
        case .update, .install, .launch, .resume: runGameAction(action)
        default: break
        }
    }

    private func runGameAction(_ action: LauncherAction) {
        guard !workingOnGame, supportsGame else { return }
        let requestedUpdate = action == .update || action == .install
        let displayed = nativeRelease?.game
        refreshLocal()
        if requestedUpdate && (action != primaryAction || displayed != nativeRelease?.game) { return }
        guard game != nil || requestedUpdate else { return }
        let destination = gameURL
        let store = NativeGameStore(updates: updates)
        let candidate = nativeRelease
        operation = requestedUpdate ? (action == .install ? .installing : .updating) : .opening
        nativeError = nil
        launchError = nil
        gameTask = Task {
            var failure: String?
            var openedGame = false
            defer {
                operation = nil
                preparationProgress = nil
                gameTask = nil
                if openedGame && !Task.isCancelled {
                    NSApp.terminate(nil)
                } else {
                    refreshLocal()
                    if let failure { nativeError = failure }
                }
            }
            do {
                if requestedUpdate, let candidate {
                    _ = try await Task.detached(priority: .userInitiated) {
                        try store.install(candidate, at: destination, isRunning: Self.running(at:))
                    }.value
                }
                if requestedUpdate { return }
                try Task.checkCancellation()
                let target = try NativeGame.read(at: destination)
                if !Self.running(at: destination) {
                    operation = .preparingGame
                    try await prepareGame(for: target)
                    try Task.checkCancellation()
                    operation = .opening
                }
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.allowsRunningApplicationSubstitution = false
                _ = try await NSWorkspace.shared.openApplication(at: target.url, configuration: configuration)
                openedGame = true
            } catch is CancellationError {
            } catch {
                if !requestedUpdate { launchError = error.localizedDescription }
                else { failure = error.localizedDescription }
            }
        }
    }

    private func prepareGame(for game: NativeGame) async throws {
        let files = FileManager.default
        let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let cache = files.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("local.bd2.game")
        let data = game.url.appendingPathComponent("Contents/Resources/Data")
        let catalog = support.appendingPathComponent("local.bd2.game/com.unity.addressables/catalog_alpha.json")
        let tools = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/MetalPrep")
        let output = support.appendingPathComponent("BD2Starter/MetalCache").appendingPathComponent(game.pcBuild)
        try files.createDirectory(at: output, withIntermediateDirectories: true)
        let runLog = output.appendingPathComponent("prepare-\(UUID().uuidString).log")
        guard files.createFile(atPath: runLog.path, contents: nil) else { throw StarterError("无法写入游戏准备日志。") }
        let log = try FileHandle(forWritingTo: runLog)
        let process = Process()
        process.executableURL = tools.appendingPathComponent("preprocess-shaders")
        process.arguments = ["--prepare-game", "--data", data.path, "--catalog", catalog.path, "--download-cache", cache.path,
                             "--output", output.path, "--vkd", tools.appendingPathComponent("vkd3d-compiler").path,
                             "--cross", tools.appendingPathComponent("spirv-cross").path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = log
        preparationProcess = process
        defer {
            preparationProcess = nil
            try? pipe.fileHandleForReading.close()
            try? log.close()
        }
        try process.run()
        // 单独等待子进程，与标准输出读取并行。大批进度行不会阻塞子进程退出。
        async let exitStatus = Self.waitForExit(process)
        do {
            for try await line in pipe.fileHandleForReading.bytes.lines {
                if let progress = GamePreparationProgress(line: line) {
                    preparationProgress = progress
                } else {
                    try log.write(contentsOf: Data((line + "\n").utf8))
                }
            }
        } catch {
            if process.isRunning { process.terminate() }
            _ = await exitStatus
            try Task.checkCancellation()
            throw error
        }
        let status = await exitStatus
        try Task.checkCancellation()
        guard status == 0 else { throw StarterError("游戏准备失败，请重试。日志位于 " + runLog.path) }
        try? files.removeItem(at: runLog)
    }

    nonisolated private static func waitForExit(_ process: Process) async -> Int32 {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                process.waitUntilExit()
                continuation.resume(returning: process.terminationStatus)
            }
        }
    }

    func chooseGame() {
        guard !workingOnGame else { return }
        let panel = NSOpenPanel()
        panel.title = "选择已安装的 Mac 游戏"
        panel.prompt = "使用此游戏"
        panel.allowedContentTypes = [.applicationBundle]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            _ = try NativeGame.read(at: url)
            try useGameLocation(url)
        } catch { nativeError = error.localizedDescription }
    }

    func chooseInstallFolder() {
        guard !workingOnGame else { return }
        let panel = NSOpenPanel()
        panel.title = "选择 Mac 游戏安装位置"
        panel.prompt = "使用此目录"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        do { try useGameLocation(folder.appendingPathComponent("BD2Game.app", isDirectory: true)) }
        catch { nativeError = error.localizedDescription }
    }

    private func useGameLocation(_ url: URL) throws {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        if path.hasPrefix(updates.resolvingSymlinksInPath().standardizedFileURL.path + "/") {
            throw StarterError("这是 Mac 更新的发布目录。请选择已安装的游戏或其他安装位置。")
        }
        if FileManager.default.fileExists(atPath: url.path) { _ = try NativeGame.read(at: url) }
        gameURL = url
        launchError = nil
        defaults.set(url, forKey: "nativeGameLocation")
        refreshLocal()
    }

    func revealGame() {
        if let game { NSWorkspace.shared.activateFileViewerSelecting([game.url]) }
    }

    func cancelAndWait() async {
        let task = gameTask
        task?.cancel()
        if let preparationProcess, preparationProcess.isRunning { preparationProcess.terminate() }
        await task?.value
    }
}
