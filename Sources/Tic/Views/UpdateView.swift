import AppKit
import SwiftUI

/// The update window: the notes for every version since this one (newest first), then Update Later /
/// Update Now. Update Now installs in place (`UpdateChecker.install`); progress and any failure show in
/// the footer, so it never goes quiet before Tic restarts. Built like the MCP setup window (an NSPanel
/// hosting SwiftUI, owned by `AppModel`).
struct UpdateView: View {
    @ObservedObject private var model = AppModel.shared
    @ObservedObject private var updates = AppModel.shared.updates

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let release = updates.available, let current = updates.currentVersion {
                header(release, current: current)
                notes(release.notes(since: current))
                Divider().opacity(0.5)
                footer(release)
            }
        }
        .frame(width: 460, height: 440)
        .background(.regularMaterial)
        .ignoresSafeArea()               // else the hidden title bar leaves a blank strip on top
        .onExitCommand { model.dismissUpdate() }
    }

    private func header(_ release: UpdateChecker.Release, current: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text("Tico v\(release.version) is available").font(.system(size: 17, weight: .semibold))
                Text("You have v\(current)").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button { model.dismissUpdate() } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain).help("Close (Esc)")
        }
        .padding(18)
    }

    private func notes(_ notes: [ReleaseNotes]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if notes.isEmpty {
                    Text("See the release page for what's new.").foregroundStyle(.secondary)
                }
                ForEach(notes) { note in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("v\(note.version)").font(.headline)
                            if let date = note.date {
                                Text(date.formatted(date: .abbreviated, time: .omitted))
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        ForEach(Array(note.sections.enumerated()), id: \.offset) { _, section in
                            VStack(alignment: .leading, spacing: 4) {
                                if !section.title.isEmpty {
                                    Text(section.title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                                }
                                ForEach(Array(section.items.enumerated()), id: \.offset) { _, item in
                                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                                        Text("•").foregroundStyle(.secondary)
                                        Text((try? AttributedString(markdown: item)) ?? AttributedString(item))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
    }

    private func footer(_ release: UpdateChecker.Release) -> some View {
        HStack(spacing: 10) {
            switch updates.installState {
            case .idle:
                Text(AppLanguage.text(
                    "将从 Tico 的 GitHub 发行版下载并重启。安装包未经 Apple 公证，请先备份便签。",
                    "Downloads from Tico's GitHub releases and restarts the app. The build is not Apple-notarized; back up your notes first."
                )).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Update Later") { model.dismissUpdate() }.keyboardShortcut(.cancelAction)
                Button("Update Now") { updates.install() }.keyboardShortcut(.defaultAction)
            case .installing:
                VStack(alignment: .leading, spacing: 4) {
                    Text(updates.stage.title).font(.callout)
                    if case let .downloading(received, total) = updates.stage {
                        if total > 0 {
                            ProgressView(value: min(1, Double(received) / Double(total)))
                            Text("""
                                \(Int(min(1, Double(received) / Double(total)) * 100))% · \
                                \(ByteCountFormatter.string(fromByteCount: received, countStyle: .file)) / \
                                \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))
                                """)
                                .font(.caption).monospacedDigit()
                        } else if received > 0 {
                            Text(ByteCountFormatter.string(fromByteCount: received, countStyle: .file)).font(.caption)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                Spacer()
                Button(AppLanguage.text("后台继续", "Continue in Background")) { model.dismissUpdate() }
            case .restartRequired(let reason):
                VStack(alignment: .leading, spacing: 6) {
                    Text(AppLanguage.text("已安装，等待重启", "Installed, waiting to restart"))
                    Text(reason).font(.caption).textSelection(.enabled)
                }
                Spacer()
                Button(AppLanguage.text("重新启动", "Restart")) { updates.retryRestart() }
            case .failed(let reason):
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(updates.stage.title) · \(reason)")
                        .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button(AppLanguage.text("重试", "Retry")) { updates.install() }
                        Button("Open Release Page") { updates.openReleasePage() }
                        Button("Close") { model.dismissUpdate() }.keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
        .padding(18)
    }
}
