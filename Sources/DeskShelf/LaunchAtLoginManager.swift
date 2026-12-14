import Foundation
import AppKit

final class LaunchAtLoginManager: ObservableObject {
    static let shared = LaunchAtLoginManager()

    private let agentLabel = "com.deskshelf.desktop.agent"
    private let legacyAgentLabel = "com.macfences.desktop.agent"

    @Published var isEnabled: Bool = false

    private var launchAgentsDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library")
            .appendingPathComponent("LaunchAgents")
    }

    private var plistURL: URL {
        launchAgentsDir.appendingPathComponent("\(agentLabel).plist")
    }

    private var legacyPlistURL: URL {
        launchAgentsDir.appendingPathComponent("\(legacyAgentLabel).plist")
    }

    private init() {
        cleanLegacyAgent()
        refreshStatus()
    }

    private func cleanLegacyAgent() {
        if FileManager.default.fileExists(atPath: legacyPlistURL.path) {
            try? FileManager.default.removeItem(at: legacyPlistURL)
        }
    }

    func refreshStatus() {
        isEnabled = FileManager.default.fileExists(atPath: plistURL.path)
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            enableLaunchAtLogin()
        } else {
            disableLaunchAtLogin()
        }
        refreshStatus()
    }

    func toggle() {
        setEnabled(!isEnabled)
    }

    private func resolveExecutablePath() -> String {
        let installedAppExec = "/Applications/DeskShelf.app/Contents/MacOS/DeskShelf"
        if FileManager.default.isExecutableFile(atPath: installedAppExec) {
            return installedAppExec
        }
        if let bundleExec = Bundle.main.executablePath {
            return bundleExec
        }
        return ProcessInfo.processInfo.arguments.first ?? installedAppExec
    }

    private func enableLaunchAtLogin() {
        do {
            try FileManager.default.createDirectory(at: launchAgentsDir, withIntermediateDirectories: true)
            let execPath = resolveExecutablePath()
            let plistDict: [String: Any] = [
                "Label": agentLabel,
                "ProgramArguments": [execPath],
                "RunAtLoad": true,
                "KeepAlive": false,
                "ProcessType": "Interactive"
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
            try data.write(to: plistURL, options: .atomic)
        } catch {
            NSLog("Failed to write LaunchAgent plist: \(error)")
        }
    }

    private func disableLaunchAtLogin() {
        if FileManager.default.fileExists(atPath: plistURL.path) {
            do {
                try FileManager.default.removeItem(at: plistURL)
            } catch {
                NSLog("Failed to remove LaunchAgent plist: \(error)")
            }
        }
    }
}
