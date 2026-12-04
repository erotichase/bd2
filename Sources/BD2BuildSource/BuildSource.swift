import BD2Core
import Foundation

@main
enum BuildSource {
    static func main() async {
        do {
            let args = CommandLine.arguments
            guard args.count == 3 else { throw LauncherError("用法：BD2BuildSource <目标 PC 构建> <素材缓存目录>") }
            let build = args[1]
            let library = GameLibrary(root: URL(fileURLWithPath: args[2], isDirectory: true))
            guard library.installed?.version != build else { return }
            let release = try await GameCatalog.latest()
            guard release.version == build else {
                throw LauncherError("官方 PC 构建为 \(release.version)，本次 Mac 适配需要 \(build)。请提供匹配的已解包目录。")
            }
            print("正在下载并校验官方 PC 构建 \(build)…")
            try await library.install(release) { _ in }
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }
}
