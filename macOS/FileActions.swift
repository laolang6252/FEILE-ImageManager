import Foundation

enum FileActions {
    static func paste(_ source: URL, into folder: URL) throws {
        let sourcePath = source.resolvingSymlinksInPath().standardizedFileURL.path
        let folderPath = folder.resolvingSymlinksInPath().standardizedFileURL.path
        guard folderPath != sourcePath, !folderPath.hasPrefix(sourcePath + "/") else {
            throw CocoaError(.fileWriteInvalidFileName, userInfo: [
                NSLocalizedDescriptionKey: "不能将文件夹复制到自身或其子文件夹。"
            ])
        }

        let manager = FileManager.default
        let isDirectory = (try source.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true
        let ext = isDirectory ? "" : source.pathExtension
        let stem = ext.isEmpty ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
        var number = 0
        while true {
            let suffix = number == 0 ? "" : number == 1 ? " 副本" : " 副本 \(number)"
            let name = stem + suffix + (ext.isEmpty ? "" : "." + ext)
            let target = folder.appendingPathComponent(name)
            do {
                try manager.copyItem(at: source, to: target)
                return
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                number += 1
            }
        }
    }

    static func rename(_ source: URL, to name: String) throws -> URL {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name != ".", name != "..", !name.contains("/"), !name.contains(":"), !name.contains("\0") else {
            throw CocoaError(.fileWriteInvalidFileName, userInfo: [
                NSLocalizedDescriptionKey: "请输入有效的名称。"
            ])
        }
        guard name != source.lastPathComponent else { return source }
        let target = source.deletingLastPathComponent().appendingPathComponent(name)
        try FileManager.default.moveItem(at: source, to: target)
        return target
    }

    static func updatedPath(_ path: String, from source: URL, to target: URL) -> String {
        let prefix = source.path + "/"
        if path == source.path { return target.path }
        guard path.hasPrefix(prefix) else { return path }
        return target.path + "/" + path.dropFirst(prefix.count)
    }
}
