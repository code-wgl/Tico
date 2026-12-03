import Foundation

enum CloudSyncTarget: Equatable {
    case webDAV(address: String, username: String)
    case googleDrive(folder: URL)

    static func configured(in defaults: UserDefaults = .standard) -> Self? {
        let webDAV = defaults.bool(forKey: "webdavEnabled")
        let drive = defaults.bool(forKey: "googleDriveSyncEnabled")
        switch (webDAV, drive) {
        case (true, false):
            return .webDAV(address: defaults.string(forKey: "webdavURL") ?? "",
                           username: defaults.string(forKey: "webdavUsername") ?? "")
        case (false, true):
            let path = defaults.string(forKey: "googleDriveFolderPath") ?? ""
            guard path.hasPrefix("/") else { return nil }
            return .googleDrive(folder: URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL)
        default:
            return nil
        }
    }

    func exchange(database: AppDatabase) async throws -> [SyncOperation] {
        switch self {
        case .webDAV(let address, let username):
            guard let url = URL(string: address), let password = try WebDAVCredentials.load() else {
                throw WebDAVError.invalidConfiguration
            }
            let configuration = try WebDAVConfiguration(baseURL: url, username: username)
            let client = try WebDAVClient(configuration: configuration, password: password)
            try await client.verifyAuthentication()
            return try await WebDAVSyncExchange.exchange(database: database, client: client)
        case .googleDrive(let folder):
            return try await GoogleDriveSyncExchange.exchange(database: database, folder: folder)
        }
    }

    var localChangesSavedMessage: String {
        switch self {
        case .webDAV:
            AppLanguage.text("本地更改已上传。", "Local changes uploaded.")
        case .googleDrive:
            AppLanguage.text("本地更改已写入 Drive 文件夹。", "Local changes saved to the Drive folder.")
        }
    }

    var completionMessage: String {
        switch self {
        case .webDAV:
            AppLanguage.text("同步完成", "Sync complete")
        case .googleDrive:
            AppLanguage.text(
                "已与 Drive 文件夹同步，云端传输状态请查看 Google Drive。",
                "Synced with the Drive folder. Check Google Drive for transfer status."
            )
        }
    }
}
