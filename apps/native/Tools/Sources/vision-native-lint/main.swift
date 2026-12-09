import Foundation
import VisionNativeTools

// vision-native-lint [--update-baseline] [--repo <path>]
let arguments = Array(CommandLine.arguments.dropFirst())
do {
    let repo = try RepoRoot.resolve(arguments: arguments, currentDirectory: FileManager.default.currentDirectoryPath)
    let report = try NativeLint.run(repo: repo, arguments: RepoRoot.strip(arguments))
    print(report.summary.joined(separator: "\n"))
    if !report.failures.isEmpty {
        FileHandle.standardError.write(Data("\nnative-lint failed:\n\(report.failures.joined(separator: "\n"))\n".utf8))
        exit(1)
    }
    print("native-lint ok")
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
