import Darwin
import Foundation

/// Drive for desktop transports completed backup files. SQLite always opens local scratch copies.
struct GoogleDriveBackupStore: Sendable {
    let folder: URL

    enum Failure: LocalizedError, Equatable {
        case unavailableFolder
        case noBackups
        case invalidBackupLocation

        var errorDescription: String? {
            switch self {
            case .unavailableFolder:
                AppLanguage.text("Google Drive 文件夹不可用，请确认桌面版正在运行。", "The Google Drive folder is unavailable. Check Drive for desktop.")
            case .noBackups:
                AppLanguage.text("此文件夹中还没有 Tico 备份。", "There are no Tico backups in this folder yet.")
            case .invalidBackupLocation:
                AppLanguage.text("请选择 Google Drive 的 Backups 文件夹中的 Tico 备份。", "Select a Tico backup from the Google Drive Backups folder.")
            }
        }
    }

    func backupDirectory() throws -> URL {
        let directory = try backupDirectoryURL()
        guard FileManager.default.fileExists(atPath: directory.path) else { throw Failure.noBackups }
        try validateBackupDirectory(directory)
        return directory
    }

    private func backupDirectoryURL() throws -> URL {
        let root = folder.standardizedFileURL
        let values = try? root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values?.isDirectory == true, values?.isSymbolicLink == false else {
            throw Failure.unavailableFolder
        }
        return root.appendingPathComponent("Backups", isDirectory: true)
    }

    func save(database: AppDatabase, preferences: BackupPreferences, now: Date = Date()) throws -> URL {
        let directory = try backupDirectoryURL()
        let fm = FileManager.default
        // Create only the dedicated child. An unavailable Drive mount must not be replaced by a local folder.
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch CocoaError.fileWriteFileExists {
            // Check the existing entry below before using it.
        }
        try validateBackupDirectory(directory)

        return try withScratchDirectory { scratch in
            let source = scratch.appendingPathComponent("snapshot.ticbackup")
            try database.writeBackup(to: source, preferences: preferences)

            let timestamp = ISO8601DateFormatter().string(from: now).replacingOccurrences(of: ":", with: "-")
            let name = "Tico-\(timestamp)-\(UUID().uuidString).ticbackup"
            let destination = directory.appendingPathComponent(name)
            try coordinatedWrite(destination) { coordinatedURL in
                let staging = coordinatedURL.deletingLastPathComponent()
                    .appendingPathComponent(".tico-backup-\(UUID().uuidString).part")
                defer { try? fm.removeItem(at: staging) }
                try fm.copyItem(at: source, to: staging)
                try publish(staging, as: coordinatedURL)
            }
            return destination
        }
    }

    func restore(from file: URL, into database: AppDatabase) throws -> Int {
        let directory = try backupDirectory()
        let source = file.standardizedFileURL
        guard source.pathExtension.lowercased() == "ticbackup",
              source.deletingLastPathComponent().path == directory.path else {
            throw Failure.invalidBackupLocation
        }

        return try withScratchDirectory { scratch in
            let staged = scratch.appendingPathComponent("restore.ticbackup")
            let coordinator = NSFileCoordinator()
            var coordinationError: NSError?
            var copyResult: Result<Void, Error>?
            // A coordinated read lets Drive materialize streamed files before copying them.
            coordinator.coordinate(readingItemAt: source, options: .withoutChanges, error: &coordinationError) { coordinatedURL in
                copyResult = Result {
                    let values = try coordinatedURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    guard values.isRegularFile == true, values.isSymbolicLink == false else {
                        throw Failure.invalidBackupLocation
                    }
                    try FileManager.default.copyItem(at: coordinatedURL, to: staged)
                }
            }
            if let coordinationError { throw coordinationError }
            guard let copyResult else { throw Failure.invalidBackupLocation }
            try copyResult.get()
            return try database.importBackup(from: staged).notes.count
        }
    }

    private func validateBackupDirectory(_ directory: URL) throws {
        let values = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values?.isDirectory == true, values?.isSymbolicLink == false else {
            throw Failure.unavailableFolder
        }
    }

    private func withScratchDirectory<T>(_ operation: (URL) throws -> T) throws -> T {
        let fm = FileManager.default
        let scratch = fm.temporaryDirectory.appendingPathComponent("tico-drive-backup-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: scratch) }
        return try operation(scratch)
    }

    private func coordinatedWrite(_ url: URL, operation: (URL) throws -> Void) throws {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        coordinator.coordinate(writingItemAt: url, options: [], error: &coordinationError) { coordinatedURL in
            result = Result { try operation(coordinatedURL) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw Failure.unavailableFolder }
        try result.get()
    }

    private func publish(_ staging: URL, as destination: URL) throws {
        // Stage and publish within the same directory. The final name appears in one step,
        // and a competing file at that name is never overwritten.
        let result = renamex_np(staging.path, destination.path, UInt32(RENAME_EXCL))
        if result != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
