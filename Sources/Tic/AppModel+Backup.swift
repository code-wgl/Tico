import AppKit
import Foundation
import UniformTypeIdentifiers

extension AppModel {
    func exportBackup() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Tico Backup.ticbackup"
        panel.allowedContentTypes = [UTType(filenameExtension: "ticbackup") ?? .data]
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            guard response == .OK, let self, let url = panel.url else { return }
            Task { @MainActor in
                do {
                    let database = self.database
                    let snapshotPreferences = try await self.prepareBackupPreferences()
                    try await Task.detached { try database.writeBackup(to: url, preferences: snapshotPreferences) }.value
                    let alert = NSAlert()
                    alert.messageText = AppLanguage.text("备份已保存", "Backup saved")
                    alert.informativeText = AppLanguage.text(
                        "备份包含便签、任务、图片及剪贴板内容，文件未加密，请妥善保管。",
                        "Your backup contains notes, tasks, images and clipboard contents. It is not encrypted; keep it safe."
                    )
                    alert.runModal()
                } catch {
                    let alert = NSAlert(error: error)
                    alert.messageText = AppLanguage.text("备份失败", "Could not save backup")
                    alert.runModal()
                }
            }
        }
    }

    func restoreBackupCopies() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "ticbackup") ?? .data]
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            guard response == .OK, let self, let url = panel.url, self.confirmBackupRestore() else { return }
            Task { @MainActor in
                do {
                    let database = self.database
                    let result = try await Task.detached { try database.importBackup(from: url) }.value
                    let alert = NSAlert()
                    alert.messageText = AppLanguage.text("恢复完成", "Restore complete")
                    alert.informativeText = AppLanguage.text(
                        "已添加 \(result.notes.count) 张便签副本，可在便签列表中查看。",
                        "Added \(result.notes.count) note copies. Find them in the lists menu."
                    )
                    alert.runModal()
                } catch {
                    let alert = NSAlert(error: error)
                    alert.messageText = AppLanguage.text("恢复失败", "Could not restore backup")
                    alert.runModal()
                }
            }
        }
    }

    func backUpToGoogleDrive() {
        guard let store = beginGoogleDriveBackupOperation() else { return }
        googleDriveBackupStatus = AppLanguage.text("正在制作备份…", "Preparing backup…")
        Task { @MainActor in
            defer { isGoogleDriveBackupBusy = false }
            do {
                let preferences = try await prepareBackupPreferences()
                let database = self.database
                _ = try await Task.detached { try store.save(database: database, preferences: preferences) }.value
                googleDriveBackupStatus = AppLanguage.text(
                    "备份已保存到 Backups 文件夹。请在 Google Drive 桌面版中查看上传进度。",
                    "Backup saved to Backups. Check Drive for desktop for upload progress."
                )
            } catch {
                googleDriveBackupStatus = error.localizedDescription
            }
        }
    }

    func restoreGoogleDriveBackup() {
        guard let store = beginGoogleDriveBackupOperation() else { return }
        googleDriveBackupStatus = nil
        Task { @MainActor in
            defer { isGoogleDriveBackupBusy = false }
            do {
                let directory = try await Task.detached { try store.backupDirectory() }.value
                let panel = NSOpenPanel()
                panel.directoryURL = directory
                panel.allowedContentTypes = [UTType(filenameExtension: "ticbackup") ?? .data]
                panel.allowsMultipleSelection = false
                panel.resolvesAliases = false
                NSApp.activate(ignoringOtherApps: true)
                guard panel.runModal() == .OK, let url = panel.url, confirmBackupRestore() else { return }

                googleDriveBackupStatus = AppLanguage.text("正在恢复备份…", "Restoring backup…")
                let database = self.database
                let count = try await Task.detached { try store.restore(from: url, into: database) }.value
                googleDriveBackupStatus = AppLanguage.text(
                    "已恢复 \(count) 张便签副本，可在便签列表中查看。",
                    "Restored \(count) note copies. Find them in the lists menu."
                )
            } catch {
                googleDriveBackupStatus = error.localizedDescription
            }
        }
    }

    private func beginGoogleDriveBackupOperation() -> GoogleDriveBackupStore? {
        guard !isGoogleDriveBackupBusy, !isCloudSyncRunning, !automaticBackupRunning else { return nil }
        guard let path = UserDefaults.standard.string(forKey: "googleDriveFolderPath"), !path.isEmpty else {
            googleDriveBackupStatus = AppLanguage.text("请先选择 Google Drive 文件夹。", "Choose a Google Drive folder first.")
            return nil
        }
        isGoogleDriveBackupBusy = true
        return GoogleDriveBackupStore(folder: URL(fileURLWithPath: path, isDirectory: true))
    }

    private func prepareBackupPreferences() async throws -> BackupPreferences {
        defer { resumeClipboardCapture() }
        try await prepareClipboardForUpdate()
        await windows.flushPendingWrites()
        let defaults = UserDefaults.standard
        return BackupPreferences(clipboardNoteID: clipboardNoteID?.uuidString,
                                 clipboardCaptureEnabled: clipboardCaptureEnabled,
                                 appLanguage: defaults.string(forKey: "appLanguage"),
                                 newNoteColor: defaults.string(forKey: "newNoteColor"),
                                 newNoteGlass: defaults.object(forKey: "newNoteGlass") as? Bool,
                                 newNoteOpacity: defaults.object(forKey: "newNoteOpacity") as? Double,
                                 newNotePinned: defaults.object(forKey: "newNotePinned") as? Bool,
                                 newNoteHideCompleted: defaults.object(forKey: "newNoteHideCompleted") as? Bool)
    }

    private func confirmBackupRestore() -> Bool {
        let confirmation = NSAlert()
        confirmation.messageText = AppLanguage.text("恢复为便签副本？", "Restore notes as copies?")
        confirmation.informativeText = AppLanguage.text(
            "备份中的便签会作为新副本添加。备份保存了偏好设置，但恢复时不会更改当前设置。",
            "The backup's notes will be added as copies. Preferences are saved in the backup but not applied during restore."
        )
        confirmation.addButton(withTitle: AppLanguage.text("恢复副本", "Restore Copies"))
        confirmation.addButton(withTitle: AppLanguage.text("取消", "Cancel"))
        return confirmation.runModal() == .alertFirstButtonReturn
    }
}
