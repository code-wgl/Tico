import AppKit
import SwiftUI

struct GoogleDriveSettingsView: View {
    @AppStorage("googleDriveFolderPath") private var folderPath = ""
    @AppStorage("googleDriveSyncEnabled") private var syncEnabled = false
    @AppStorage("webdavEnabled") private var webDAVEnabled = false
    @State private var isChoosingFolder = false

    @ObservedObject private var model = AppModel.shared
    private var isBusy: Bool { model.isCloudSyncRunning || model.isGoogleDriveBackupBusy || isChoosingFolder }

    var body: some View {
        Section {
            Text(AppLanguage.text(
                "登录 Google Drive 桌面版，再选择“我的云端硬盘”中的私人文件夹。多台 Mac 请使用同一个云端文件夹。",
                "Sign in to Google Drive for desktop, then select a private folder in My Drive. " +
                "Use the same Drive folder on each Mac."
            ))
            .font(.caption).foregroundStyle(.secondary)

            LabeledContent(AppLanguage.text("文件夹", "Folder")) {
                HStack {
                    if !folderPath.isEmpty {
                        Text(verbatim: (folderPath as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .help(folderPath)
                    }
                    Button(folderPath.isEmpty
                           ? AppLanguage.text("选择文件夹…", "Choose Folder…")
                           : AppLanguage.text("更改…", "Change…")) { chooseFolder() }
                        .disabled(isBusy)
                }
            }

            Toggle(AppLanguage.text("通过 Google Drive 同步", "Sync with Google Drive"), isOn: $syncEnabled)
                .disabled(isBusy || (!syncEnabled && (folderPath.isEmpty || webDAVEnabled)))
                .onChange(of: syncEnabled) { enabled in
                    if enabled { model.requestCloudSync() }
                }
            if webDAVEnabled {
                Text(AppLanguage.text("关闭 WebDAV 同步后即可切换到 Google Drive。", "Turn off WebDAV sync to switch to Google Drive."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(AppLanguage.text(
                "便签版本历史（含任务、图片和剪贴板内容）会以未加密文件写入此文件夹。" +
                "等待 Google Drive 完成传输，关闭便签或重启 Tico 以接收更改。",
                "Note revision history, including tasks, images and clipboard contents, is stored here unencrypted. " +
                "Wait for Google Drive to finish transferring files, then close notes or restart Tico to receive changes."
            ))
            .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(AppLanguage.text("立即同步", "Sync Now")) { model.requestCloudSync() }
                    .disabled(!syncEnabled || webDAVEnabled || isBusy)
                if syncEnabled && !webDAVEnabled && model.hasActiveCloudConflict {
                    Button(AppLanguage.text("解决冲突", "Resolve Conflict")) { model.resolveCloudConflict() }
                        .disabled(isBusy)
                }
            }
            if syncEnabled && !webDAVEnabled, let status = model.syncStatus {
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text(AppLanguage.text("Google Drive 同步", "Google Drive Sync"))
        }

        Section {
            Text(AppLanguage.text(
                "完整备份包含便签、任务、图片和剪贴板记录。文件未加密，恢复时会添加副本。",
                "A full backup contains notes, tasks, images and clipboard history. " +
                "Backup files are not encrypted. Restore adds note copies."
            ))
            .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(AppLanguage.text("备份到 Google Drive…", "Back Up to Google Drive…")) { model.backUpToGoogleDrive() }
                Button(AppLanguage.text("从 Google Drive 恢复…", "Restore from Google Drive…")) { model.restoreGoogleDriveBackup() }
            }
            .disabled(folderPath.isEmpty || isBusy)
            if let status = model.googleDriveBackupStatus {
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text(AppLanguage.text("Google Drive 备份", "Google Drive Backup"))
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.message = AppLanguage.text(
            "请选择 Google Drive 桌面版中用于 Tico 的私人文件夹。",
            "Choose a private Google Drive for desktop folder for Tico."
        )
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if !folderPath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: folderPath, isDirectory: true)
        }
        isChoosingFolder = true
        panel.begin { response in
            defer { isChoosingFolder = false }
            guard response == .OK, let folder = panel.url, !model.isCloudSyncRunning,
                  !model.isGoogleDriveBackupBusy, folder.path != folderPath else { return }
            syncEnabled = false
            folderPath = folder.path
        }
    }
}
