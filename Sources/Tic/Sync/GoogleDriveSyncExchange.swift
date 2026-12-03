import Darwin
import Foundation

enum GoogleDriveSyncExchange {
    static func exchange(database: AppDatabase, folder: URL) async throws -> [SyncOperation] {
        try await SyncRevisionExchange.exchange(database: database, store: GoogleDriveRevisionStore(folder: folder))
    }
}

private enum GoogleDriveRevisionError: LocalizedError {
    case unavailable, invalidRevision, modifiedRevision

    var errorDescription: String? {
        switch self {
        case .unavailable:
            AppLanguage.text(
                "无法访问 Google Drive 同步文件夹。请打开 Google Drive 桌面版，并检查所选文件夹。",
                "The Google Drive sync folder is unavailable. Open Drive for desktop and check the selected folder."
            )
        case .invalidRevision:
            AppLanguage.text("Google Drive 里的同步文件无效。", "A sync file in Google Drive is invalid.")
        case .modifiedRevision:
            AppLanguage.text("Google Drive 中的同步文件已被修改。", "A sync file in Google Drive was modified.")
        }
    }
}

/// Finder exposes Drive files through File Provider. Keep its blocking file operations off the
/// main actor, and only publish complete revisions without ever replacing an existing revision.
private actor GoogleDriveRevisionStore: SyncRevisionStore {
    private let folder: URL
    private var revisions: URL { folder.appendingPathComponent("Revisions", isDirectory: true) }

    init(folder: URL) { self.folder = folder.standardizedFileURL }

    func list() throws -> [String] {
        let fm = FileManager.default
        let rootValues = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard folder.isFileURL, rootValues?.isDirectory == true, rootValues?.isSymbolicLink == false else {
            throw GoogleDriveRevisionError.unavailable
        }
        do {
            // The selected root must already exist. A missing Drive mount must never be recreated.
            try fm.createDirectory(at: revisions, withIntermediateDirectories: false)
        } catch CocoaError.fileWriteFileExists {
            // Another sync may already have created the directory.
        }
        let values = try revisions.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink == false else {
            throw GoogleDriveRevisionError.unavailable
        }
        return try fm.contentsOfDirectory(atPath: revisions.path).sorted()
    }

    func download(name: String) throws -> Data {
        let url = revisions.appendingPathComponent(name, isDirectory: false)
        try validateRevision(url)
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var result: Result<Data, Error>?
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { coordinatedURL in
            result = Result {
                try validateRevision(coordinatedURL)
                return try Data(contentsOf: coordinatedURL)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw GoogleDriveRevisionError.unavailable }
        return try result.get()
    }

    private func validateRevision(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink == false else {
            throw GoogleDriveRevisionError.invalidRevision
        }
    }

    func upload(name: String, data: Data) throws {
        let destination = revisions.appendingPathComponent(name, isDirectory: false)
        let stage = revisions.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: false)
        defer { try? FileManager.default.removeItem(at: stage) }
        try data.write(to: stage, options: .withoutOverwriting)
        let result = renamex_np(stage.path, destination.path, UInt32(RENAME_EXCL))
        if result == 0 { return }
        let code = errno
        if code == EEXIST {
            guard try download(name: name) == data else { throw GoogleDriveRevisionError.modifiedRevision }
            return
        }
        throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
}
