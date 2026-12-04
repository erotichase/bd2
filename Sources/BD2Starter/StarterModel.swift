import AppKit
import BD2Core
import SwiftUI
import UniformTypeIdentifiers

enum LauncherAction: String {
    case checking = "正在检查…", retry = "重试", launch = "启动游戏", resume = "返回游戏"
    case recheck = "重新检查"
    case update = "更新", install = "安装", choose = "选择已有游戏…"
    case updating = "更新中…", installing = "安装中…", opening = "正在打开…"
    case resetting = "正在重置…"

    case preparingGame = "准备中…"
    var changesPackage: Bool { self == .updating || self == .installing }
}

struct GamePreparationProgress {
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
    @AppStorage("showFPS") var showFPS = false
    @Published private(set) var game: NativeGame?
    @Published private(set) var nativeRelease: NativeRelease?
    @Published private(set) var officialBuild: String?
    @Published private(set) var officialVersion: String?
    @Published private(set) var checking = false
    @Published private(set) var operation: LauncherAction?
    var workingOnGame: Bool { operation != nil }
    @Published private(set) var gameRunning = false
    @Published private(set) var gameProfileInUse = false
    @Published private(set) var resetNotice: String?
    @Published var confirmingReset = false
    @Published private(set) var catalogError: String?
    @Published private(set) var nativeError: String?

    private var gameTask: Task<Void, Never>?
    private var launchAfterCheck = false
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
        officialBuild = UserDefaults.standard.string(forKey: "lastOfficialPCBuild")
        refreshLocal()
    }

    var status: NativeLaunchStatus {
        NativeLaunchStatus.resolve(installed: game, available: nativeRelease, official: officialBuild,
                                   requiredVersion: officialVersion)
    }
    var primaryAction: LauncherAction {
        if let operation { return operation }
        if gameRunning { return .resume }
        if checking { return .checking }
        if catalogError != nil { return .retry }
        switch status {
        case .update: return .update
        case .install: return .install
        case .waiting: return .recheck
        case .ready: return launchError == nil ? .launch : .retry
        case .missing: return .choose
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

    nonisolated private static func runningGame(at url: URL) -> NSRunningApplication? {
        let target = url.resolvingSymlinksInPath().standardizedFileURL.path
        return NSRunningApplication.runningApplications(withBundleIdentifier: "local.bd2.game").first {
            !$0.isTerminated && $0.executableURL?.lastPathComponent != "BD2ResetLogin" &&
                $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path == target
        }
    }

    func updateRunning() {
        gameProfileInUse = NSRunningApplication.runningApplications(withBundleIdentifier: "local.bd2.game").contains { !$0.isTerminated }
        gameRunning = game != nil && Self.runningGame(at: gameURL) != nil
    }

    var resetBlocker: String? {
        if workingOnGame || checking { return "请等待当前操作完成。" }
        if gameProfileInUse { return "请先退出游戏，再重置缓存。" }
        guard let game, supportsGame else { return "请先安装并选择 Mac 游戏。" }
        return game.supportsLoginReset ? nil : "请先更新游戏，再重置缓存。"
    }

    // 所有游戏副本共用登录资料，跨启动器串行处理启动、换版和重置。
    private func lockGameOperation() throws -> FileHandle {
        let root = GameLibrary().root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let fd = open(root.appendingPathComponent(".game-operation.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw StarterError("无法锁定游戏资料目录。") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw StarterError("另一个启动器正在操作游戏，请稍后重试。") }
        return handle
    }

    func resetLoginCache() {
        refreshLocal()
        if let resetBlocker { nativeError = resetBlocker; return }
        guard let game else { return }
        launchAfterCheck = false
        launchError = nil
        nativeError = nil
        resetNotice = nil
        operation = .resetting
        gameTask = Task {
            var failure: String?
            do {
                let lock = try lockGameOperation()
                defer { try? lock.close() }
                updateRunning()
                guard !gameProfileInUse else { throw StarterError("请先退出游戏，再重置缓存。") }
                try await Task.detached(priority: .userInitiated) { try game.resetLogin() }.value
            } catch { failure = error.localizedDescription }
            operation = nil
            gameTask = nil
            refreshLocal()
            if let failure { nativeError = failure }
            else { resetNotice = "登录缓存已重置，下次启动需要重新登录。" }
        }
    }

    private var versionToCheck: String? { supportsGame ? (game?.version ?? nativeRelease?.game.version) : nil }

    func refresh(launchIfReady: Bool = false) {
        guard !workingOnGame else { return }
        launchAfterCheck = launchAfterCheck || launchIfReady
        guard !checking else { return }
        refreshLocal()
        checking = true
        catalogError = nil
        let reportedVersion = versionToCheck
        Task {
            do {
                async let build = GameCatalog.latest().version
                async let version = Self.latestClientVersion(for: reportedVersion)
                let (pcBuild, clientVersion) = try await (build, version)
                officialBuild = pcBuild
                officialVersion = clientVersion
                defaults.set(pcBuild, forKey: "lastOfficialPCBuild")
            }
            catch {
                catalogError = error.localizedDescription
            }
            checking = false
            refreshLocal()
            if reportedVersion != versionToCheck {
                refresh()
                return
            }
            let shouldLaunch = launchAfterCheck
            launchAfterCheck = false
            if status != .ready || shouldLaunch { launchError = nil }
            if shouldLaunch && (primaryAction == .launch || primaryAction == .resume) {
                runGameAction(primaryAction)
            }
        }
    }

    nonisolated private static var preparationTool: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/MetalPrep/preprocess-shaders")
    }

    nonisolated private static func latestClientVersion(for reported: String?) async throws -> String? {
        guard let reported else { return nil }
        let process = Process()
        process.executableURL = preparationTool
        process.arguments = ["--client-version", reported]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let status = await waitForExit(process)
        let version = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard status == 0, NativeGame.validVersion(version) else { throw StarterError("无法从官方服务读取客户端版本，请重试。") }
        return version
    }

    func openLink(_ url: URL) {
        guard StarterLink.accepts(url) else {
            nativeError = "此链接不适用于独立 PC 渠道。"
            return
        }
        refresh(launchIfReady: true)
    }

    func performPrimaryAction() {
        let action = primaryAction
        switch action {
        case .retry: refresh(launchIfReady: launchError != nil && catalogError == nil)
        case .recheck: refresh()
        case .choose: chooseGame()
        case .launch: refresh(launchIfReady: true)
        case .update, .install, .resume: runGameAction(action)
        default: break
        }
    }

    private func runGameAction(_ action: LauncherAction) {
        guard !workingOnGame, supportsGame else { return }
        let requestedUpdate = action == .update || action == .install
        let displayed = nativeRelease?.game
        refreshLocal()
        guard action == primaryAction, !requestedUpdate || displayed == nativeRelease?.game else { return }
        let destination = gameURL
        let store = NativeGameStore(updates: updates)
        let candidate = nativeRelease
        operation = requestedUpdate ? (action == .install ? .installing : .updating) : .opening
        nativeError = nil
        launchError = nil
        resetNotice = nil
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
                    if !Task.isCancelled && ((requestedUpdate && failure == nil) || launchError != nil) { refresh() }
                    else { refreshLocal() }
                    if let failure { nativeError = failure }
                }
            }
            do {
                let lock = action == .resume ? nil : try lockGameOperation()
                defer { try? lock?.close() }
                if requestedUpdate, let candidate {
                    _ = try await store.install(candidate, at: destination) { Self.runningGame(at: $0) != nil }
                }
                if requestedUpdate { return }
                try Task.checkCancellation()
                let target = try NativeGame.read(at: destination)
                guard target == game else { return }
                if let running = Self.runningGame(at: destination) {
                    openedGame = running.activate(options: [.activateAllWindows])
                    return
                }
                guard action == .launch else { return }
                operation = .preparingGame
                try await prepareGame(for: target)
                try Task.checkCancellation()
                operation = .opening
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.allowsRunningApplicationSubstitution = false
                configuration.environment = showFPS
                    ? ["MTL_HUD_ENABLED": "1", "MTL_HUD_ELEMENTS": "fps"]
                    : ["MTL_HUD_ENABLED": "0"]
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
        let tools = Self.preparationTool.deletingLastPathComponent()
        let output = support.appendingPathComponent("BD2Starter/MetalCache").appendingPathComponent(game.pcBuild)
        try files.createDirectory(at: output, withIntermediateDirectories: true)
        let runLog = output.appendingPathComponent("prepare-\(UUID().uuidString).log")
        guard files.createFile(atPath: runLog.path, contents: nil) else { throw StarterError("无法写入游戏准备日志。") }
        let log = try FileHandle(forWritingTo: runLog)
        let process = Process()
        process.executableURL = Self.preparationTool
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
        launchAfterCheck = false
        launchError = nil
        resetNotice = nil
        defaults.set(url, forKey: "nativeGameLocation")
        refresh()
    }

    func revealGame() {
        if let game { NSWorkspace.shared.activateFileViewerSelecting([game.url]) }
    }

    func cancelAndWait() async {
        let task = gameTask
        if operation != .resetting { task?.cancel() }
        if let preparationProcess, preparationProcess.isRunning { preparationProcess.terminate() }
        await task?.value
    }
}
