import Foundation
import AppKit
import UserNotifications

/// Semantic version representation supporting `v` prefix, 2-or-3-part versions,
/// pre-release identifiers (e.g. `0.2.0-beta.1`), and build metadata (`+...`).
struct SemanticVersion: Comparable, Equatable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: [String]

    var description: String {
        let core = "\(major).\(minor).\(patch)"
        if prerelease.isEmpty {
            return core
        }
        return "\(core)-\(prerelease.joined(separator: "."))"
    }

    init?(string: String) {
        var trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        // Strip build metadata (+...)
        if let plusIndex = trimmed.firstIndex(of: "+") {
            trimmed = String(trimmed[..<plusIndex])
        }
        guard !trimmed.isEmpty else { return nil }

        let mainAndPre = trimmed.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numericParts = mainAndPre[0].split(separator: ".")
        guard (1...3).contains(numericParts.count) else { return nil }

        guard let major = Int(numericParts[0]), major >= 0 else { return nil }
        let minor: Int
        if numericParts.count >= 2 {
            guard let parsed = Int(numericParts[1]), parsed >= 0 else { return nil }
            minor = parsed
        } else {
            minor = 0
        }
        let patch: Int
        if numericParts.count >= 3 {
            guard let parsed = Int(numericParts[2]), parsed >= 0 else { return nil }
            patch = parsed
        } else {
            patch = 0
        }

        let prerelease: [String]
        if mainAndPre.count == 2 {
            let preStr = String(mainAndPre[1])
            guard !preStr.isEmpty else { return nil }
            prerelease = preStr.split(separator: ".").map(String.init)
        } else {
            prerelease = []
        }

        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        // Stable release has higher precedence than pre-release
        switch (lhs.prerelease.isEmpty, rhs.prerelease.isEmpty) {
        case (true, true):
            return false
        case (true, false):
            return false
        case (false, true):
            return true
        case (false, false):
            let count = min(lhs.prerelease.count, rhs.prerelease.count)
            for i in 0..<count {
                let a = lhs.prerelease[i]
                let b = rhs.prerelease[i]
                if a == b { continue }
                switch (Int(a), Int(b)) {
                case let (aInt?, bInt?):
                    return aInt < bInt
                case (_?, nil):
                    // Numeric identifiers always have lower precedence than non-numeric
                    return true
                case (nil, _?):
                    return false
                case (nil, nil):
                    return a < b
                }
            }
            return lhs.prerelease.count < rhs.prerelease.count
        }
    }
}

struct GitHubRelease: Codable, Equatable {
    let tagName: String
    let name: String?
    let htmlURL: URL
    let body: String?
    let publishedAt: String?
    let draft: Bool
    let prerelease: Bool

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case htmlURL = "html_url"
        case body
        case publishedAt = "published_at"
        case draft
        case prerelease
    }

    var displayVersion: String {
        if let parsed = SemanticVersion(string: tagName) {
            return parsed.description
        }
        if tagName.hasPrefix("v") || tagName.hasPrefix("V") {
            return String(tagName.dropFirst())
        }
        return tagName
    }
}

@MainActor
final class UpdateChecker: NSObject, ObservableObject {
    static let shared = UpdateChecker()

    static let repositoryOwner = "blue1st"
    static let repositoryName = "mac-desk-shelf"
    static let releasesPageURL = URL(string: "https://github.com/\(repositoryOwner)/\(repositoryName)/releases")!
    static let latestReleasePageURL = URL(string: "https://github.com/\(repositoryOwner)/\(repositoryName)/releases/latest")!
    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/\(repositoryOwner)/\(repositoryName)/releases/latest")!
    static let homebrewUpgradeCommand = "brew upgrade --cask deskshelf"

    /// Default automatic check cadence: once per day (24 hours).
    static let checkInterval: TimeInterval = 24 * 60 * 60
    /// Periodic wake/timer tick to evaluate whether `checkInterval` has elapsed.
    private static let schedulerTickInterval: TimeInterval = 60 * 60

    private static let autoCheckDefaultsKey = "DeskShelf.autoCheckForUpdates"
    private static let lastCheckDateDefaultsKey = "DeskShelf.lastUpdateCheckDate"
    private static let lastNotifiedTagDefaultsKey = "DeskShelf.lastNotifiedUpdateTag"
    private static let skippedTagDefaultsKey = "DeskShelf.skippedUpdateTag"
    private static let cachedETagDefaultsKey = "DeskShelf.latestReleaseETag"
    private static let cachedReleaseDefaultsKey = "DeskShelf.cachedLatestRelease"

    private static let notificationCategoryIdentifier = "DESKSHELF_UPDATE_AVAILABLE"
    private static let openReleaseActionIdentifier = "DESKSHELF_OPEN_RELEASE"

    @Published var autoCheckEnabled: Bool {
        didSet {
            UserDefaults.standard.set(autoCheckEnabled, forKey: Self.autoCheckDefaultsKey)
            if autoCheckEnabled {
                startScheduler()
                checkIfDue()
            } else {
                stopScheduler()
            }
        }
    }

    @Published private(set) var isChecking: Bool = false
    @Published private(set) var availableUpdate: GitHubRelease? = nil
    @Published private(set) var lastCheckedDate: Date? = nil
    @Published private(set) var skippedTag: String? = nil

    var shouldShowMenuBarUpdateBadge: Bool {
        guard let update = availableUpdate else { return false }
        return update.tagName != skippedTag
    }

    private var hasStarted = false
    private var schedulerTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var activeCheckTask: Task<CheckOutcome, Never>?

    private enum CheckOutcome {
        case updateAvailable(GitHubRelease)
        case upToDate
        case failed(String)
    }

    var currentVersion: String {
        if let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           !short.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return short
        }
        return "0.0.0"
    }

    private var supportsUserNotifications: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    private override init() {
        self.autoCheckEnabled = UserDefaults.standard.object(forKey: Self.autoCheckDefaultsKey) as? Bool ?? true
        self.lastCheckedDate = UserDefaults.standard.object(forKey: Self.lastCheckDateDefaultsKey) as? Date
        self.skippedTag = UserDefaults.standard.string(forKey: Self.skippedTagDefaultsKey)
        super.init()
        restoreCachedUpdateIfStillNewer()
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true

        configureNotificationsIfAvailable()

        if autoCheckEnabled {
            startScheduler()
            // Delay the first check slightly so launch stays responsive and network settles after login.
            DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { [weak self] in
                self?.checkIfDue()
            }
        }
    }

    func checkIfDue() {
        guard autoCheckEnabled else { return }
        if let last = lastCheckedDate, Date().timeIntervalSince(last) < Self.checkInterval {
            return
        }
        Task { [weak self] in
            await self?.performCheck(userInitiated: false)
        }
    }

    func checkNowManually() {
        Task { [weak self] in
            await self?.performCheck(userInitiated: true)
        }
    }

    func openReleasesPage() {
        let targetURL = availableUpdate?.htmlURL ?? Self.releasesPageURL
        NSWorkspace.shared.open(targetURL)
    }

    func presentAvailableUpdateAlert() {
        guard let release = availableUpdate else {
            openReleasesPage()
            return
        }
        showUpdateAvailableAlert(for: release)
    }

    // MARK: - Scheduling

    private func startScheduler() {
        stopScheduler()

        let timer = Timer(timeInterval: Self.schedulerTickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkIfDue()
            }
        }
        timer.tolerance = 300
        RunLoop.main.add(timer, forMode: .common)
        schedulerTimer = timer

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 10.0) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.checkIfDue()
                }
            }
        }
    }

    private func stopScheduler() {
        schedulerTimer?.invalidate()
        schedulerTimer = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
    }

    // MARK: - Update Check Execution

    private func performCheck(userInitiated: Bool) async {
        let outcome: CheckOutcome
        if let existingTask = activeCheckTask {
            outcome = await existingTask.value
        } else {
            isChecking = true
            let task = Task<CheckOutcome, Never> { [weak self] in
                guard let self else { return .upToDate }
                return await self.fetchLatestReleaseAndEvaluate()
            }
            activeCheckTask = task
            outcome = await task.value
            activeCheckTask = nil
            isChecking = false
        }

        switch outcome {
        case .updateAvailable(let release):
            availableUpdate = release
            if userInitiated {
                showUpdateAvailableAlert(for: release)
            } else {
                notifyInBackgroundIfNeeded(for: release)
            }

        case .upToDate:
            availableUpdate = nil
            clearStaleUpdateFlagsIfNeeded()
            if userInitiated {
                showUpToDateAlert()
            }

        case .failed(let message):
            NSLog("DeskShelf update check failed: %@", message)
            if userInitiated {
                showErrorAlert(message: message)
            }
        }
    }

    private func fetchLatestReleaseAndEvaluate() async -> CheckOutcome {
        do {
            guard let release = try await fetchLatestRelease() else {
                recordSuccessfulCheckDate()
                return .upToDate
            }

            recordSuccessfulCheckDate()

            guard !release.draft, !release.prerelease else {
                return .upToDate
            }

            if isReleaseNewerThanCurrent(release) {
                return .updateAvailable(release)
            } else {
                return .upToDate
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func fetchLatestRelease() async throws -> GitHubRelease? {
        var request = URLRequest(url: Self.latestReleaseAPIURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("DeskShelf/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let cachedRelease = loadCachedRelease()
        if cachedRelease != nil,
           let cachedETag = UserDefaults.standard.string(forKey: Self.cachedETagDefaultsKey),
           !cachedETag.isEmpty {
            request.setValue(cachedETag, forHTTPHeaderField: "If-None-Match")
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw UpdateCheckError.invalidResponse
        }

        switch http.statusCode {
        case 200:
            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            saveCachedRelease(release, etag: http.value(forHTTPHeaderField: "ETag"))
            return release

        case 304:
            if let cachedRelease {
                return cachedRelease
            }
            // Cache was unexpectedly empty; retry without ETag.
            UserDefaults.standard.removeObject(forKey: Self.cachedETagDefaultsKey)
            return try await fetchLatestRelease()

        case 404:
            // Repository has no published stable releases yet.
            return nil

        case 403, 429:
            // Unauthenticated GitHub API rate limit exceeded; fall back to the public Releases redirect URL.
            if let fallback = try await fetchLatestReleaseViaWebRedirect() {
                saveCachedRelease(fallback, etag: nil)
                return fallback
            }
            throw UpdateCheckError.httpStatus(http.statusCode)

        default:
            throw UpdateCheckError.httpStatus(http.statusCode)
        }
    }

    /// Fallback when GitHub REST API is rate-limited: follow `releases/latest` web redirect
    /// and parse the tag name from `.../releases/tag/<tag>`.
    private func fetchLatestReleaseViaWebRedirect() async throws -> GitHubRelease? {
        var request = URLRequest(url: Self.latestReleasePageURL)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("DeskShelf/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200...399).contains(http.statusCode),
              let finalURL = http.url else {
            return nil
        }

        let components = finalURL.pathComponents
        guard let tagIndex = components.firstIndex(of: "tag"),
              components.indices.contains(tagIndex + 1) else {
            return nil
        }

        let tagName = components[tagIndex + 1]
        guard !tagName.isEmpty else { return nil }

        return GitHubRelease(
            tagName: tagName,
            name: "DeskShelf \(tagName)",
            htmlURL: finalURL,
            body: nil,
            publishedAt: nil,
            draft: false,
            prerelease: tagName.contains("-")
        )
    }

    private func isReleaseNewerThanCurrent(_ release: GitHubRelease) -> Bool {
        guard let latest = SemanticVersion(string: release.tagName),
              let current = SemanticVersion(string: currentVersion) else {
            return false
        }
        return current < latest
    }

    // MARK: - Persistence & Cache

    private func recordSuccessfulCheckDate() {
        let now = Date()
        lastCheckedDate = now
        UserDefaults.standard.set(now, forKey: Self.lastCheckDateDefaultsKey)
    }

    private func saveCachedRelease(_ release: GitHubRelease, etag: String?) {
        if let encoded = try? JSONEncoder().encode(release) {
            UserDefaults.standard.set(encoded, forKey: Self.cachedReleaseDefaultsKey)
        }
        if let etag, !etag.isEmpty {
            UserDefaults.standard.set(etag, forKey: Self.cachedETagDefaultsKey)
        }
    }

    private func loadCachedRelease() -> GitHubRelease? {
        guard let data = UserDefaults.standard.data(forKey: Self.cachedReleaseDefaultsKey) else {
            return nil
        }
        return try? JSONDecoder().decode(GitHubRelease.self, from: data)
    }

    private func restoreCachedUpdateIfStillNewer() {
        guard let cached = loadCachedRelease(),
              !cached.draft,
              !cached.prerelease,
              isReleaseNewerThanCurrent(cached) else {
            clearStaleUpdateFlagsIfNeeded()
            return
        }
        availableUpdate = cached
    }

    private func clearStaleUpdateFlagsIfNeeded() {
        if let skipped = UserDefaults.standard.string(forKey: Self.skippedTagDefaultsKey),
           let skippedVer = SemanticVersion(string: skipped),
           let currentVer = SemanticVersion(string: currentVersion),
           skippedVer <= currentVer {
            UserDefaults.standard.removeObject(forKey: Self.skippedTagDefaultsKey)
            skippedTag = nil
        }
        if let notified = UserDefaults.standard.string(forKey: Self.lastNotifiedTagDefaultsKey),
           let notifiedVer = SemanticVersion(string: notified),
           let currentVer = SemanticVersion(string: currentVersion),
           notifiedVer <= currentVer {
            UserDefaults.standard.removeObject(forKey: Self.lastNotifiedTagDefaultsKey)
        }
    }

    // MARK: - macOS User Notifications

    private func configureNotificationsIfAvailable() {
        guard supportsUserNotifications else { return }

        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let openAction = UNNotificationAction(
            identifier: Self.openReleaseActionIdentifier,
            title: "GitHub Release を開く",
            options: [.foreground]
        )
        let category = UNNotificationCategory(
            identifier: Self.notificationCategoryIdentifier,
            actions: [openAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
    }

    private func notifyInBackgroundIfNeeded(for release: GitHubRelease) {
        let skippedTag = UserDefaults.standard.string(forKey: Self.skippedTagDefaultsKey)
        if skippedTag == release.tagName {
            return
        }

        let lastNotifiedTag = UserDefaults.standard.string(forKey: Self.lastNotifiedTagDefaultsKey)
        if lastNotifiedTag == release.tagName {
            return
        }

        guard supportsUserNotifications else {
            UserDefaults.standard.set(release.tagName, forKey: Self.lastNotifiedTagDefaultsKey)
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            switch settings.authorizationStatus {
            case .authorized, .provisional:
                self.postUpdateNotification(for: release)
            case .notDetermined:
                let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
                if granted {
                    self.postUpdateNotification(for: release)
                } else {
                    UserDefaults.standard.set(release.tagName, forKey: Self.lastNotifiedTagDefaultsKey)
                }
            default:
                // Notifications are disabled in System Settings; menu bar indicator still surfaces the update.
                UserDefaults.standard.set(release.tagName, forKey: Self.lastNotifiedTagDefaultsKey)
            }
        }
    }

    private func postUpdateNotification(for release: GitHubRelease) {
        let content = UNMutableNotificationContent()
        content.title = "DeskShelf のアップデートがあります"
        content.subtitle = "v\(release.displayVersion) が公開されました（現在: v\(currentVersion)）"
        content.body = "クリックして更新内容の確認やダウンロードページを開けます。"
        content.sound = .default
        content.categoryIdentifier = Self.notificationCategoryIdentifier
        content.userInfo = [
            "tagName": release.tagName,
            "htmlURL": release.htmlURL.absoluteString
        ]

        let request = UNNotificationRequest(
            identifier: "deskshelf.update.\(release.tagName)",
            content: content,
            trigger: nil
        )

        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                NSLog("Failed to deliver DeskShelf update notification: %@", error.localizedDescription)
            }
        }
        UserDefaults.standard.set(release.tagName, forKey: Self.lastNotifiedTagDefaultsKey)
    }

    // MARK: - Alerts

    private func showUpdateAvailableAlert(for release: GitHubRelease) {
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "DeskShelf v\(release.displayVersion) が利用可能です"

        var lines: [String] = [
            "現在のバージョン: v\(currentVersion) → 最新バージョン: v\(release.displayVersion)"
        ]
        if let notes = trimmedReleaseNotes(release.body) {
            lines.append("")
            lines.append("主な変更点:")
            lines.append(notes)
        }
        lines.append("")
        lines.append("Homebrew で導入している場合は `\(Self.homebrewUpgradeCommand)` でも更新できます。")

        alert.informativeText = lines.joined(separator: "\n")
        alert.addButton(withTitle: "GitHub Release を開く")
        alert.addButton(withTitle: "Homebrew コマンドをコピー")
        alert.addButton(withTitle: "後で")

        alert.showsSuppressionButton = true
        let skippedTag = UserDefaults.standard.string(forKey: Self.skippedTagDefaultsKey)
        alert.suppressionButton?.title = "このバージョン（v\(release.displayVersion)）の自動通知をスキップ"
        alert.suppressionButton?.state = (skippedTag == release.tagName) ? .on : .off

        let response = alert.runModal()

        if alert.suppressionButton?.state == .on {
            UserDefaults.standard.set(release.tagName, forKey: Self.skippedTagDefaultsKey)
            self.skippedTag = release.tagName
        } else if skippedTag == release.tagName {
            UserDefaults.standard.removeObject(forKey: Self.skippedTagDefaultsKey)
            self.skippedTag = nil
        }

        switch response {
        case .alertFirstButtonReturn:
            NSWorkspace.shared.open(release.htmlURL)
        case .alertSecondButtonReturn:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(Self.homebrewUpgradeCommand, forType: .string)
        default:
            break
        }
    }

    private func showUpToDateAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "DeskShelf は最新です"
        alert.informativeText = "現在のバージョン（v\(currentVersion)）は最新のリリースです。"
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Release ページを開く")
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.open(Self.releasesPageURL)
        }
    }

    private func showErrorAlert(message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "アップデートの確認に失敗しました"
        alert.informativeText = "GitHub から最新のリリース情報を取得できませんでした。\nネットワーク接続を確認してもう一度お試しください。\n\n詳細: \(message)"
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Release ページを開く")
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.open(Self.releasesPageURL)
        }
    }

    private func trimmedReleaseNotes(_ body: String?) -> String? {
        guard let body else { return nil }
        let rawLines = body
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }

        var cleaned: [String] = []
        for line in rawLines {
            if line.isEmpty && (cleaned.isEmpty || cleaned.last == "") {
                continue
            }
            cleaned.append(line)
            if cleaned.count >= 10 {
                break
            }
        }
        while cleaned.last == "" {
            cleaned.removeLast()
        }
        guard !cleaned.isEmpty else { return nil }

        var joined = cleaned.joined(separator: "\n")
        let wasTruncatedByLines = rawLines.count > 10
        if joined.count > 500 {
            joined = String(joined.prefix(500)) + "…"
        } else if wasTruncatedByLines {
            joined += "\n…"
        }
        return joined
    }
}

extension UpdateChecker: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let actionIdentifier = response.actionIdentifier
        let urlString = response.notification.request.content.userInfo["htmlURL"] as? String

        Task { @MainActor in
            if actionIdentifier == UpdateChecker.openReleaseActionIdentifier {
                if let urlString, let url = URL(string: urlString) {
                    NSWorkspace.shared.open(url)
                } else {
                    UpdateChecker.shared.openReleasesPage()
                }
            } else if actionIdentifier == UNNotificationDefaultActionIdentifier {
                if UpdateChecker.shared.availableUpdate != nil {
                    UpdateChecker.shared.presentAvailableUpdateAlert()
                } else if let urlString, let url = URL(string: urlString) {
                    NSWorkspace.shared.open(url)
                } else {
                    UpdateChecker.shared.openReleasesPage()
                }
            }
        }
        completionHandler()
    }
}

private enum UpdateCheckError: LocalizedError {
    case invalidResponse
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "無効なサーバー応答を受信しました。"
        case .httpStatus(let code):
            return "HTTP ステータス \(code) が返されました。"
        }
    }
}
