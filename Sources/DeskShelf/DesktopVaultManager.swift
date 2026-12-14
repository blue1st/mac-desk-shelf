import Foundation
import AppKit

enum DesktopVaultError: LocalizedError {
    case failedToCreateVault(Error)
    case failedToEvacuate(fileName: String, underlying: Error)
    case failedToRestore(fileName: String, underlying: Error)

    var errorDescription: String? {
        switch self {
        case .failedToCreateVault(let error):
            return "退避フォルダの作成に失敗しました: \(error.localizedDescription)"
        case .failedToEvacuate(let fileName, let error):
            return "「\(fileName)」をデスクトップから退避できませんでした: \(error.localizedDescription)"
        case .failedToRestore(let fileName, let error):
            return "「\(fileName)」をデスクトップに戻せませんでした: \(error.localizedDescription)"
        }
    }
}

struct EvacuatedFileResult {
    let itemId: UUID
    let vaultPath: String
    let originalDesktopPath: String
}

/// Manages evacuating Desktop items into a hidden dedicated folder under the user's home directory
/// (`~/.DeskShelfVault`) when placed under DeskShelf management, and restoring them back to `~/Desktop`
/// when removed from management.
final class DesktopVaultManager {
    static let shared = DesktopVaultManager()

    static let vaultFolderName = ".DeskShelfVault"

    private let fileManager = FileManager.default

    private init() {}

    /// Dedicated hidden vault directory directly under the user's home directory (`~/.DeskShelfVault`).
    var vaultDirectoryURL: URL {
        fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent(Self.vaultFolderName, isDirectory: true)
            .standardizedFileURL
    }

    /// User's Desktop directory (`~/Desktop`).
    var desktopDirectoryURL: URL {
        let desktop = fileManager.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
        return desktop.standardizedFileURL
    }

    /// Ensures the hidden vault directory exists and is marked invisible in Finder.
    @discardableResult
    func ensureVaultDirectory() throws -> URL {
        var dirURL = vaultDirectoryURL
        if !fileManager.fileExists(atPath: dirURL.path) {
            do {
                try fileManager.createDirectory(at: dirURL, withIntermediateDirectories: true)
            } catch {
                throw DesktopVaultError.failedToCreateVault(error)
            }
        }
        var resourceValues = URLResourceValues()
        resourceValues.isHidden = true
        try? dirURL.setResourceValues(resourceValues)
        return dirURL
    }

    /// Returns true if a file, directory, alias, or symlink (including broken symlinks) exists at `path`.
    func itemExistsOnDisk(atPath path: String) -> Bool {
        if fileManager.fileExists(atPath: path) {
            return true
        }
        return (try? fileManager.attributesOfItem(atPath: path)) != nil
    }

    /// Resolves file reference URLs (`file:///.file/id=...`) to regular file path URLs without resolving symlinks.
    func normalizeFileURL(_ url: URL) -> URL {
        let pathURL = (url as NSURL).filePathURL ?? url
        return pathURL.standardizedFileURL
    }

    /// Returns true if `url` is a direct child of `~/Desktop` (excluding `~/Desktop` itself and system metadata).
    func isDirectChildOfDesktop(_ url: URL) -> Bool {
        let normalized = normalizeFileURL(url)
        let itemPath = stripTrailingSlash(normalized.path)
        let canonicalDesktop = stripTrailingSlash(desktopDirectoryURL.resolvingSymlinksInPath().path)
        let parentCanonical = stripTrailingSlash(
            normalized.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().path
        )

        guard !itemPath.isEmpty, itemPath != canonicalDesktop else {
            return false
        }
        guard parentCanonical == canonicalDesktop else {
            return false
        }

        let fileName = normalized.lastPathComponent
        if fileName.isEmpty || fileName == ".DS_Store" || fileName == ".localized" {
            return false
        }
        return true
    }

    /// Returns true if `url` resides inside `~/.DeskShelfVault`.
    func isInsideVault(_ url: URL) -> Bool {
        let normalized = normalizeFileURL(url)
        let vaultCanonical = stripTrailingSlash(vaultDirectoryURL.resolvingSymlinksInPath().path)
        let parentCanonical = stripTrailingSlash(
            normalized.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().path
        )
        return parentCanonical == vaultCanonical || parentCanonical.hasPrefix(vaultCanonical + "/")
    }

    /// Moves a Desktop item into `~/.DeskShelfVault/<itemId>/<originalName>` so it disappears from Desktop.
    func evacuateDesktopItem(at sourceURL: URL, itemId: UUID = UUID()) throws -> EvacuatedFileResult {
        let normalizedSource = normalizeFileURL(sourceURL)
        let fileName = normalizedSource.lastPathComponent
        let vaultRoot = try ensureVaultDirectory()

        let itemContainer = vaultRoot.appendingPathComponent(itemId.uuidString, isDirectory: true)
        do {
            try fileManager.createDirectory(at: itemContainer, withIntermediateDirectories: true)
        } catch {
            throw DesktopVaultError.failedToEvacuate(fileName: fileName, underlying: error)
        }

        let destinationURL = itemContainer.appendingPathComponent(fileName)
        do {
            try fileManager.moveItem(at: normalizedSource, to: destinationURL)
            return EvacuatedFileResult(
                itemId: itemId,
                vaultPath: destinationURL.standardizedFileURL.path,
                originalDesktopPath: normalizedSource.path
            )
        } catch {
            try? fileManager.removeItem(at: itemContainer)
            throw DesktopVaultError.failedToEvacuate(fileName: fileName, underlying: error)
        }
    }

    /// Restores an evacuated item from `~/.DeskShelfVault` back to `~/Desktop`.
    /// If the original filename is already taken on `~/Desktop`, restores with a non-colliding suffix.
    /// Returns the restored URL on Desktop, or `nil` if the evacuated file no longer exists on disk.
    @discardableResult
    func restoreDesktopItem(vaultPath: String, originalDesktopPath: String) throws -> URL? {
        let vaultURL = URL(fileURLWithPath: vaultPath).standardizedFileURL
        let fileName = vaultURL.lastPathComponent

        guard itemExistsOnDisk(atPath: vaultURL.path) else {
            cleanupEmptyContainerIfInsideVault(forFileAt: vaultURL)
            return nil
        }

        let preferredURL = URL(fileURLWithPath: originalDesktopPath).standardizedFileURL
        let destinationDir = preferredURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: destinationDir.path) {
            try? fileManager.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        }

        let restoreURL = uniqueRestoreURL(preferredURL: preferredURL, sourceURL: vaultURL)
        do {
            try fileManager.moveItem(at: vaultURL, to: restoreURL)
        } catch {
            throw DesktopVaultError.failedToRestore(fileName: fileName, underlying: error)
        }

        cleanupEmptyContainerIfInsideVault(forFileAt: vaultURL)
        return restoreURL
    }

    /// Opens `~/.DeskShelfVault` in Finder (creating it first if needed).
    func revealVaultInFinder() {
        if let dirURL = try? ensureVaultDirectory() {
            NSWorkspace.shared.open(dirURL)
        }
    }

    // MARK: - Helpers

    private func uniqueRestoreURL(preferredURL: URL, sourceURL: URL) -> URL {
        if !itemExistsOnDisk(atPath: preferredURL.path) {
            return preferredURL
        }

        let directory = preferredURL.deletingLastPathComponent()
        let fileName = preferredURL.lastPathComponent

        var isDir: ObjCBool = false
        let existsAsDir = fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDir) && isDir.boolValue
        let isPackage = NSWorkspace.shared.isFilePackage(atPath: sourceURL.path)
        let treatAsExtensionless = existsAsDir && !isPackage

        let ext = preferredURL.pathExtension
        let hasUsableExtension = !treatAsExtensionless && !ext.isEmpty && !fileName.hasPrefix(".")
        let baseName = hasUsableExtension
            ? preferredURL.deletingPathExtension().lastPathComponent
            : fileName

        var counter = 2
        while true {
            let candidateName = hasUsableExtension
                ? "\(baseName) \(counter).\(ext)"
                : "\(baseName) \(counter)"
            let candidateURL = directory.appendingPathComponent(candidateName)
            if !itemExistsOnDisk(atPath: candidateURL.path) {
                return candidateURL
            }
            counter += 1
        }
    }

    private func cleanupEmptyContainerIfInsideVault(forFileAt fileURL: URL) {
        let containerURL = fileURL.deletingLastPathComponent().standardizedFileURL
        let vaultCanonical = stripTrailingSlash(vaultDirectoryURL.resolvingSymlinksInPath().path)
        let containerParentCanonical = stripTrailingSlash(
            containerURL.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().path
        )

        // Safety guard: only remove direct UUID subdirectories of ~/.DeskShelfVault
        guard containerParentCanonical == vaultCanonical else { return }

        if let contents = try? fileManager.contentsOfDirectory(atPath: containerURL.path),
           contents.allSatisfy({ $0 == ".DS_Store" }) {
            try? fileManager.removeItem(at: containerURL)
        }
    }

    private func stripTrailingSlash(_ path: String) -> String {
        if path.count > 1 && path.hasSuffix("/") {
            return String(path.dropLast())
        }
        return path
    }
}
