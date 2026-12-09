import Foundation
import VisionNativeTools

// vision-native-data <copy-real|demo-sync|compare|demo-reset> [args] [--execute]
do {
    let code = try NativeData.run(
        Array(CommandLine.arguments.dropFirst()), home: NativeData.home(), print: { print($0) })
    exit(code)
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
