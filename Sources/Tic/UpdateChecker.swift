import AppKit
import Foundation
import Combine
import UserNotifications

/// Checks GitHub Releases for a newer Tic and surfaces it quietly: a menu-bar item while an update
/// exists, a dot on the menu-bar icon until the user has looked, and one notification banner per
/// new version. Either opens the update window (`UpdateView`): the notes for every version since this
/// one, then Update Now, which installs it (`UpdateInstaller`) and restarts Tic.
@MainActor
final class UpdateChecker: ObservableObject {
    struct Release: Sendable, Equatable {
        let version: String   // "0.6.0" (tag without the leading "v")
        let url: URL          // the GitHub release page
        /// Notes for recent published releases, newest first; `notes(since:)` picks the ones to show.
        var notes: [ReleaseNotes] = []

        /// What's new since `current`: the notes of every newer version, newest first.
        func notes(since current: String) -> [ReleaseNotes] {
            notes.filter { UpdateChecker.isNewer($0.version, than: current) }
        }
    }

    enum InstallState: Equatable {
        case idle
        case installing
        case restartRequired(String)
        case failed(String)
    }

    enum CheckResult: Equatable {
        case updateAvailable
        case upToDate
        case failed(String)
    }

    @Published private(set) var isChecking = false

    /// A release newer than the running build, if the last check found one.
    @Published private(set) var available: Release?

    /// True while `available` hasn't been looked at yet — drives the dot on the menu-bar icon.
    /// Cleared (and remembered per version) once the menu is opened with the item in it, or the
    /// item is clicked.
    @Published private(set) var isUnseen = false

    /// Where an Update Now is at; drives the update window's footer and the menu item.
    @Published private(set) var installState = InstallState.idle

    @Published private(set) var stage = UpdateInstaller.Stage.downloading(0, 0)
    static let automaticInstallKey = "automaticallyInstallUpdates"

    // Set only after the final saves and successful launch of the relaunch helper.
    private(set) var canTerminateForUpdate = false

    /// The menu item's title; also how the menu-tracking observer recognises our menu.
    var menuTitle: String? {
        guard let available else { return nil }
        switch installState {
        case .idle: return "Update Available: v\(available.version)…"
        case .installing: return "\(stage.title) · v\(available.version)…"
        case .restartRequired: return AppLanguage.text("重新启动以完成更新", "Restart to finish updating")
        case .failed: return AppLanguage.text("更新失败", "Update failed") + " · v\(available.version)…"
        }
    }

    /// The running build's `CFBundleShortVersionString`. Nil under `swift run` (no bundle), which
    /// disables the checker entirely.
    let currentVersion: String?

    /// The list, not `releases/latest`: one request brings the notes for every version since this one.
    private nonisolated static let releasesURL =
        URL(string: "https://api.github.com/repos/code-wgl/Tico/releases?per_page=20")!
    static let latestReleasePage = URL(string: "https://github.com/code-wgl/Tico/releases/latest")!
    private static let interval: TimeInterval = 24 * 60 * 60
    private static let notifiedVersionKey = "updateNotifiedVersion"
    private static let seenVersionKey = "updateSeenVersion"

    private let defaults: UserDefaults
    private let fetch: @Sendable () async throws -> Release
    private let notify: @MainActor (Release, String) async -> Void
    private let installer: @Sendable (Release, @escaping UpdateInstaller.Report) async throws -> Void
    private let restart: @MainActor () async throws -> Void
    private var loop: Task<Void, Never>?
    private var activeCheck: Task<CheckResult, Never>?

    /// The parameters exist for tests; the app uses the defaults (GitHub + a real banner).
    init(
        currentVersion: String? = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
        defaults: UserDefaults = .standard,
        fetch: @escaping @Sendable () async throws -> Release = UpdateChecker.fetchLatest,
        notify: @escaping @MainActor (Release, String) async -> Void = UpdateChecker.postBanner,
        installer: @escaping @Sendable (Release, @escaping UpdateInstaller.Report) async throws -> Void = UpdateChecker.installOverRunningApp,
        restart: @escaping @MainActor () async throws -> Void = UpdateChecker.relaunch
    ) {
        self.currentVersion = currentVersion
        self.defaults = defaults
        self.fetch = fetch
        self.notify = notify
        self.installer = installer
        self.restart = restart

        // Opening the menu (and so seeing the item) counts as "seen": the dot goes once it closes.
        NotificationCenter.default.addObserver(
            forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main
        ) { [weak self] note in
            nonisolated(unsafe) let menu = note.object as? NSMenu   // queue: .main, so this is main-actor safe
            MainActor.assumeIsolated {
                guard let self, let menu, let title = self.menuTitle,
                      menu.items.contains(where: { $0.title == title }) else { return }
                self.markSeen()
            }
        }
    }

    /// Check shortly after launch (so it never competes with restoring notes), then daily.
    func start() {
        guard currentVersion != nil else {
            NSLog("[Tic] update check disabled: no bundle version (swift run?)")
            return
        }
        loop?.cancel()
        loop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            while !Task.isCancelled {
                await self?.checkInBackground()
                try? await Task.sleep(for: .seconds(Self.interval))
            }
        }
    }

    func checkInBackground() async {
        guard await check() == .updateAvailable,
              defaults.bool(forKey: Self.automaticInstallKey) else { return }
        install()
    }

    @discardableResult
    func check() async -> CheckResult {
        guard let currentVersion else {
            return .failed(AppLanguage.text("无法读取当前安装的 Tico 版本。", "The installed Tico version could not be read."))
        }
        if let activeCheck { return await activeCheck.value }
        isChecking = true
        let task = Task {
            defer {
                activeCheck = nil
                isChecking = false
            }
            return await performCheck(currentVersion: currentVersion)
        }
        activeCheck = task
        return await task.value
    }

    private func performCheck(currentVersion: String) async -> CheckResult {
        do {
            let release = try await fetch()
            if installState == .installing { return .updateAvailable }
            if case .restartRequired = installState { return .updateAvailable }
            guard Self.isNewer(release.version, than: currentVersion) else {
                available = nil
                isUnseen = false
                return .upToDate
            }
            available = release
            isUnseen = defaults.string(forKey: Self.seenVersionKey) != release.version
            NSLog("[Tic] update available: v\(release.version)")
            if !defaults.bool(forKey: Self.automaticInstallKey) { await notifyOnce(release) }
            return .updateAvailable
        } catch {
            NSLog("[Tic] update check failed: \(error)")
            return .failed(error.localizedDescription)
        }
    }

    func openReleasePage() {
        guard let available else { return }
        markSeen()
        NSWorkspace.shared.open(available.url)
    }

    /// Update Now: installs `available` over this copy, then restarts into it. A failure is shown in the
    /// update window (with the release page as the way out); the installed copy is left untouched.
    func install() {
        guard let release = available, installState != .installing else { return }
        if case .restartRequired = installState { return }
        markSeen()
        installState = .installing
        stage = .downloading(0, 0)
        let (stages, continuation) = AsyncStream<UpdateInstaller.Stage>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let display = Task {
            for await next in stages { stage = next }
        }
        Task {
            do {
                try await installer(release) { continuation.yield($0) }
                continuation.finish()
                await display.value
                await finishRestart()
            } catch {
                continuation.finish()
                await display.value
                NSLog("[Tic] update install failed during \(stage.title): \(error)")
                installState = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    /// Forgets a failed attempt when the update window closes, so it opens fresh next time.
    func clearFailure() {
        if case .failed = installState { installState = .idle }
    }

    nonisolated static func installOverRunningApp(_ release: Release, report: @escaping UpdateInstaller.Report) async throws {
        do {
            try await UpdateInstaller(report: report, beforeSwap: {
                try await AppModel.shared.prepareClipboardForUpdate()
                await AppModel.shared.windows.flushPendingWrites()
            }).install(version: release.version, replacing: Bundle.main.bundleURL)
        } catch {
            await AppModel.shared.resumeClipboardCapture()
            throw error
        }
    }

    func retryRestart() {
        guard case .restartRequired = installState else { return }
        installState = .installing
        Task { await finishRestart() }
    }

    private func finishRestart() async {
        stage = .restarting
        do {
            try await restart()
        } catch {
            installState = .restartRequired(error.localizedDescription)
        }
    }

    static func relaunch() async throws {
        let model = AppModel.shared
        let helper: Process
        do {
            try await model.prepareClipboardForUpdate()
            await model.windows.flushPendingWrites()
            helper = try UpdateInstaller.relaunchAfterExit(Bundle.main.bundleURL)
        } catch {
            model.resumeClipboardCapture()
            throw error
        }
        model.updates.canTerminateForUpdate = true
        NSApp.terminate(nil)
        // terminate returns if AppKit cancels the quit (for example, another document vetoes it).
        model.updates.canTerminateForUpdate = false
        if helper.isRunning { helper.terminate() }
        model.resumeClipboardCapture()
        throw UpdateInstaller.Failure.restartDeferred
    }

    func markSeen() {
        guard let available else { return }
        isUnseen = false
        defaults.set(available.version, forKey: Self.seenVersionKey)
    }

    /// One banner per version, remembered in `defaults` so daily checks and relaunches never repeat it.
    private func notifyOnce(_ release: Release) async {
        guard let currentVersion, defaults.string(forKey: Self.notifiedVersionKey) != release.version else { return }
        defaults.set(release.version, forKey: Self.notifiedVersionKey)
        await notify(release, currentVersion)
    }

    // MARK: - Version compare

    /// Numeric, component-wise compare ("0.10.0" > "0.9.0"; "1.0" == "1.0.0"); a leading "v" is ignored.
    nonisolated static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = components(candidate), b = components(current)
        let n = max(a.count, b.count)
        for i in 0..<n {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private nonisolated static func components(_ version: String) -> [Int] {
        var s = Substring(version)
        if s.first == "v" || s.first == "V" { s = s.dropFirst() }
        return s.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
    }

    // MARK: - GitHub

    private struct GitHubRelease: Decodable {   // snake_case keys: tag_name, html_url, published_at
        struct Asset: Decodable {
            let name: String
            let state: String
        }
        let tagName: String
        let htmlUrl: URL
        let body: String?
        let publishedAt: Date?
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]

        var version: String { tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName }
    }

    nonisolated static func fetchLatest() async throws -> Release {
        var request = URLRequest(url: releasesURL, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        let status = response.statusCode
        if status == 429 || (status == 403 && (response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0"
            || response.value(forHTTPHeaderField: "Retry-After") != nil)) {
            throw FetchFailure.rateLimited
        }
        guard status == 200 else { throw FetchFailure.httpStatus(status) }
        do {
            return try parse(data)
        } catch {
            throw FetchFailure.invalidReleaseData
        }
    }

    private enum FetchFailure: LocalizedError {
        case rateLimited, httpStatus(Int), invalidReleaseData

        var errorDescription: String? {
            switch self {
            case .rateLimited:
                AppLanguage.text("GitHub 暂时限制了更新查询，请稍后重试。", "GitHub is limiting update requests. Try again later.")
            case .httpStatus(let code):
                AppLanguage.text("GitHub 更新接口返回了 HTTP \(code)。", "The GitHub update API returned HTTP \(code).")
            case .invalidReleaseData:
                AppLanguage.text("GitHub 返回的发行信息无法读取，或没有可安装的版本。", "GitHub returned unreadable release data or no installable version.")
            }
        }
    }

    /// Decodes the releases list: the newest published (non-draft, non-pre-release) version, plus the
    /// notes of every published release, newest first. Tags lose their leading "v".
    nonisolated static func parse(_ data: Data) throws -> Release {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        let published = try decoder.decode([GitHubRelease].self, from: data)
            .filter { release in
                let pieces = release.version.split(separator: ".", omittingEmptySubsequences: false)
                let validVersion = release.tagName.hasPrefix("v") && pieces.count == 3
                    && pieces.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0 >= "0" && $0 <= "9" } }
                let assets = Set(release.assets.filter { $0.state == "uploaded" }.map(\.name))
                return !release.draft && !release.prerelease && validVersion
                    && assets.isSuperset(of: ["Tico.zip", "Tico.zip.sha256"])
            }
            .sorted { isNewer($0.version, than: $1.version) }
        guard let latest = published.first else { throw URLError(.cannotParseResponse) }
        return Release(
            version: latest.version, url: latest.htmlUrl,
            notes: published.map { ReleaseNotes.parse(version: $0.version, date: $0.publishedAt, body: $0.body ?? "") }
        )
    }

    // MARK: - Banner

    /// Authorization is requested here, the first time an update is actually found, so the system
    /// prompt appears with the banner that explains it. Declined → the menu item still works and
    /// we never ask again for this version. `UNUserNotificationCenter` needs a bundle id (swift run).
    static func postBanner(_ release: Release, currentVersion: String) async {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        let granted: Bool
        do {
            granted = try await center.requestAuthorization(options: [.alert])
        } catch {
            NSLog("[Tic] notification authorization failed: \(error)")
            return
        }
        guard granted else {
            NSLog("[Tic] notifications declined; the menu item still shows the update")
            return
        }

        let content = UNMutableNotificationContent()
        content.title = "Tico v\(release.version) is available"
        content.body = "You're on v\(currentVersion). Click to see what's new and download."
        let request = UNNotificationRequest(identifier: "update-\(release.version)", content: content, trigger: nil)
        do {
            try await center.add(request)
        } catch {
            NSLog("[Tic] update notification failed: \(error)")
        }
    }
}

/// One release's notes, as git-cliff writes them: `### Features`-style headings over
/// `- *(scope)* Message` bullets. The scope is dropped; it means something to the code, not to users.
struct ReleaseNotes: Sendable, Equatable, Identifiable {
    struct Section: Sendable, Equatable {
        let title: String
        var items: [String]
    }

    let version: String
    let date: Date?
    let sections: [Section]

    var id: String { version }

    static func parse(version: String, date: Date?, body: String) -> ReleaseNotes {
        var sections: [Section] = []
        for raw in body.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("### ") {
                sections.append(Section(title: String(line.dropFirst(4)), items: []))
            } else if line.hasPrefix("- ") {
                var item = Substring(line.dropFirst(2))
                if item.hasPrefix("*("), let end = item.range(of: ")* ") { item = item[end.upperBound...] }
                if sections.isEmpty { sections.append(Section(title: "", items: [])) }
                sections[sections.count - 1].items.append(String(item))
            }
        }
        return ReleaseNotes(version: version, date: date, sections: sections)
    }
}
