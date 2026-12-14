import Foundation
import AppKit
import Combine

@MainActor
final class ShelfStore: ObservableObject {
    static let shared = ShelfStore()

    @Published var shelves: [ShelfModel] = []
    @Published var allShelvesHidden: Bool = false

    private var windowControllers: [UUID: ShelfWindowController] = [:]
    private let vault = DesktopVaultManager.shared

    /// Count of unique Desktop items currently evacuated into the hidden vault.
    var evacuatedDesktopItemCount: Int {
        Set(
            shelves
                .flatMap(\.items)
                .filter(\.isEvacuatedDesktopItem)
                .map(\.path)
        ).count
    }

    private var storageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("DeskShelf", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("shelves.json")
    }

    private var legacyStorageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("MacFences", isDirectory: true).appendingPathComponent("fences.json")
    }

    private init() {
        load()
    }

    func load() {
        if let data = try? Data(contentsOf: storageURL),
           let decoded = try? JSONDecoder().decode([ShelfModel].self, from: data),
           !decoded.isEmpty {
            self.shelves = decoded
        } else if let legacyData = try? Data(contentsOf: legacyStorageURL),
                  let decoded = try? JSONDecoder().decode([ShelfModel].self, from: legacyData),
                  !decoded.isEmpty {
            self.shelves = decoded
            save()
        } else {
            self.shelves = createDefaultShelves()
            save()
        }
        migrateExistingDesktopItemsIfNeeded()
        syncWindows()
    }

    /// Evacuates any pre-existing direct ~/Desktop items already registered in shelves.json.
    private func migrateExistingDesktopItemsIfNeeded() {
        var didMigrate = false
        var migratedByOriginalPath: [String: (vaultPath: String, originalPath: String)] = [:]

        for shelfIndex in shelves.indices {
            for itemIndex in shelves[shelfIndex].items.indices {
                let item = shelves[shelfIndex].items[itemIndex]
                guard item.originalDesktopPath == nil else { continue }

                let itemURL = vault.normalizeFileURL(item.url)
                let originalPath = itemURL.path

                if let existing = migratedByOriginalPath[originalPath] {
                    shelves[shelfIndex].items[itemIndex].path = existing.vaultPath
                    shelves[shelfIndex].items[itemIndex].originalDesktopPath = existing.originalPath
                    didMigrate = true
                    continue
                }

                guard vault.isDirectChildOfDesktop(itemURL),
                      vault.itemExistsOnDisk(atPath: originalPath) else {
                    continue
                }

                do {
                    let result = try vault.evacuateDesktopItem(at: itemURL, itemId: item.id)
                    shelves[shelfIndex].items[itemIndex].path = result.vaultPath
                    shelves[shelfIndex].items[itemIndex].originalDesktopPath = result.originalDesktopPath
                    migratedByOriginalPath[originalPath] = (result.vaultPath, result.originalDesktopPath)
                    didMigrate = true
                } catch {
                    NSLog("Failed to migrate desktop item \(originalPath): \(error)")
                }
            }
        }

        if didMigrate {
            save()
        }
    }

    func save() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(shelves)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            NSLog("Failed to save shelves: \(error)")
        }
    }

    private func createDefaultShelves() -> [ShelfModel] {
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width: Double = 340
        let height: Double = 270
        let rightX = Double(screenFrame.maxX) - width - 36
        let topY = Double(screenFrame.maxY) - height - 36

        var defaultApps: [ShelfItem] = []
        let candidatePaths = [
            "/System/Applications/Utilities/Terminal.app",
            "/System/Applications/System Settings.app",
            "/Applications/Safari.app",
            NSHomeDirectory() + "/Downloads",
            NSHomeDirectory() + "/Desktop"
        ]
        for path in candidatePaths where FileManager.default.fileExists(atPath: path) {
            defaultApps.append(ShelfItem(path: path))
        }

        let firstShelf = ShelfModel(
            title: "よく使うアプリ・フォルダ",
            frame: CodableRect(x: max(40, rightX), y: max(80, topY), width: width, height: height),
            isLocked: false,
            isCollapsed: false,
            expandedHeight: height,
            opacity: 0.68,
            themeColor: .charcoal,
            iconSize: 48,
            items: defaultApps
        )

        let secondShelf = ShelfModel(
            title: "作業ファイル・ショートカット",
            frame: CodableRect(x: max(40, rightX), y: max(40, topY - height - 24), width: width, height: 230),
            isLocked: false,
            isCollapsed: false,
            expandedHeight: 230,
            opacity: 0.68,
            themeColor: .midnight,
            iconSize: 48,
            items: []
        )

        return [firstShelf, secondShelf]
    }

    func syncWindows() {
        let currentIDs = Set(shelves.map { $0.id })

        // Close and tear down removed shelves
        let removedIDs = Array(windowControllers.keys).filter { !currentIDs.contains($0) }
        for id in removedIDs {
            if let wc = windowControllers.removeValue(forKey: id) {
                wc.destroyWindow()
            }
        }

        // Create or update existing shelves
        for shelf in shelves {
            if let wc = windowControllers[shelf.id] {
                wc.update(with: shelf, hidden: allShelvesHidden)
            } else {
                let wc = ShelfWindowController(shelfId: shelf.id, store: self)
                windowControllers[shelf.id] = wc
                wc.update(with: shelf, hidden: allShelvesHidden)
                if !allShelvesHidden {
                    wc.showWindow(nil)
                }
            }
        }
    }

    func shelf(for id: UUID) -> ShelfModel? {
        shelves.first(where: { $0.id == id })
    }

    @discardableResult
    func createNewShelf(title: String = "新規シェルフ") -> ShelfModel {
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 100, y: 100, width: 1440, height: 900)
        let offset = Double((shelves.count % 6) * 28)
        let width: Double = 320
        let height: Double = 250
        let x = Double(screenFrame.midX) - width / 2 + offset
        let y = Double(screenFrame.midY) - height / 2 - offset

        let newShelf = ShelfModel(
            title: title,
            frame: CodableRect(x: x, y: y, width: width, height: height),
            isLocked: false,
            isCollapsed: false,
            expandedHeight: height,
            opacity: 0.68,
            themeColor: .charcoal,
            iconSize: 48,
            items: []
        )
        shelves.append(newShelf)
        save()
        syncWindows()
        return newShelf
    }

    func deleteShelf(id: UUID) {
        guard let shelfIndex = shelves.firstIndex(where: { $0.id == id }) else { return }

        let pathsInOtherShelves = Set(
            shelves
                .filter { $0.id != id }
                .flatMap(\.items)
                .map(\.path)
        )

        var restoredPaths: Set<String> = []
        var failedItems: [ShelfItem] = []
        var errors: [Error] = []

        for item in shelves[shelfIndex].items {
            guard let originalDesktopPath = item.originalDesktopPath else { continue }
            guard !pathsInOtherShelves.contains(item.path),
                  !restoredPaths.contains(item.path) else {
                continue
            }

            do {
                try vault.restoreDesktopItem(vaultPath: item.path, originalDesktopPath: originalDesktopPath)
                restoredPaths.insert(item.path)
            } catch {
                NSLog("Failed to restore desktop item on shelf deletion: \(error)")
                failedItems.append(item)
                errors.append(error)
            }
        }

        if failedItems.isEmpty {
            if let wc = windowControllers.removeValue(forKey: id) {
                wc.destroyWindow()
            }
            shelves.removeAll { $0.id == id }
            save()
            syncWindows()
        } else {
            shelves[shelfIndex].items = failedItems
            save()
            syncWindows()
            presentVaultErrorAlert(
                title: "一部のファイルをデスクトップに戻せませんでした",
                errors: errors
            )
        }
    }

    func updateShelf(_ id: UUID, mutate: (inout ShelfModel) -> Void) {
        guard let idx = shelves.firstIndex(where: { $0.id == id }) else { return }
        mutate(&shelves[idx])
        save()
        if let wc = windowControllers[id] {
            wc.update(with: shelves[idx], hidden: allShelvesHidden)
        }
    }

    func updateShelfFrameFromWindow(_ id: UUID, newFrame: NSRect) {
        guard let idx = shelves.firstIndex(where: { $0.id == id }) else { return }
        shelves[idx].frame = CodableRect(newFrame)
        if !shelves[idx].isCollapsed {
            shelves[idx].expandedHeight = Double(newFrame.height)
        }
        save()
    }

    func toggleCollapse(_ id: UUID) {
        guard let idx = shelves.firstIndex(where: { $0.id == id }) else { return }
        let collapsedBarHeight: Double = 38
        var shelf = shelves[idx]

        if shelf.isCollapsed {
            let targetHeight = max(140, shelf.expandedHeight)
            let topEdge = shelf.frame.y + shelf.frame.height
            shelf.frame.y = topEdge - targetHeight
            shelf.frame.height = targetHeight
            shelf.isCollapsed = false
        } else {
            shelf.expandedHeight = max(140, shelf.frame.height)
            let topEdge = shelf.frame.y + shelf.frame.height
            shelf.frame.y = topEdge - collapsedBarHeight
            shelf.frame.height = collapsedBarHeight
            shelf.isCollapsed = true
        }

        shelves[idx] = shelf
        save()
        windowControllers[id]?.animateFrame(to: shelf.frame.nsRect, shelf: shelf)
    }

    func addItems(to shelfId: UUID, urls: [URL]) {
        guard let shelfIndex = shelves.firstIndex(where: { $0.id == shelfId }) else { return }

        var errors: [Error] = []
        var didChange = false

        for rawURL in urls {
            let normalizedURL = vault.normalizeFileURL(rawURL)
            let standardized = normalizedURL.path
            guard !standardized.isEmpty else { continue }

            if shelves[shelfIndex].items.contains(where: { $0.path == standardized }) {
                continue
            }

            if vault.isInsideVault(normalizedURL) {
                let inheritedOriginalPath = existingOriginalDesktopPath(forVaultPath: standardized)
                    ?? vault.desktopDirectoryURL.appendingPathComponent(normalizedURL.lastPathComponent).path
                shelves[shelfIndex].items.append(
                    ShelfItem(path: standardized, originalDesktopPath: inheritedOriginalPath)
                )
                didChange = true
            } else if vault.isDirectChildOfDesktop(normalizedURL),
                      vault.itemExistsOnDisk(atPath: standardized) {
                do {
                    let result = try vault.evacuateDesktopItem(at: normalizedURL)
                    shelves[shelfIndex].items.append(
                        ShelfItem(
                            id: result.itemId,
                            path: result.vaultPath,
                            originalDesktopPath: result.originalDesktopPath
                        )
                    )
                    didChange = true
                } catch {
                    NSLog("Failed to evacuate desktop item \(standardized): \(error)")
                    errors.append(error)
                    // Keep as a normal reference so nothing is lost even if moving failed.
                    shelves[shelfIndex].items.append(ShelfItem(path: standardized))
                    didChange = true
                }
            } else {
                shelves[shelfIndex].items.append(ShelfItem(path: standardized))
                didChange = true
            }
        }

        if didChange {
            save()
            if let wc = windowControllers[shelfId] {
                wc.update(with: shelves[shelfIndex], hidden: allShelvesHidden)
            }
        }

        if !errors.isEmpty {
            presentVaultErrorAlert(
                title: "デスクトップ項目の退避に失敗しました",
                errors: errors
            )
        }
    }

    func removeItem(from shelfId: UUID, itemId: UUID) {
        guard let shelfIndex = shelves.firstIndex(where: { $0.id == shelfId }),
              let itemIndex = shelves[shelfIndex].items.firstIndex(where: { $0.id == itemId }) else {
            return
        }

        let item = shelves[shelfIndex].items[itemIndex]
        if let originalDesktopPath = item.originalDesktopPath,
           !isPathReferencedElsewhere(item.path, excludingShelfId: shelfId, excludingItemId: item.id) {
            do {
                try vault.restoreDesktopItem(vaultPath: item.path, originalDesktopPath: originalDesktopPath)
            } catch {
                NSLog("Failed to restore desktop item \(item.path): \(error)")
                presentVaultErrorAlert(
                    title: "ファイルをデスクトップに戻せませんでした",
                    errors: [error]
                )
                return
            }
        }

        shelves[shelfIndex].items.remove(at: itemIndex)
        save()
        if let wc = windowControllers[shelfId] {
            wc.update(with: shelves[shelfIndex], hidden: allShelvesHidden)
        }
    }

    /// Restores every evacuated Desktop item across all shelves back to ~/Desktop and unregisters them.
    func restoreAllEvacuatedDesktopItems() {
        var restoredPaths: Set<String> = []
        var failedPaths: Set<String> = []
        var errors: [Error] = []

        for shelfIndex in shelves.indices {
            var remainingItems: [ShelfItem] = []
            for item in shelves[shelfIndex].items {
                guard let originalDesktopPath = item.originalDesktopPath else {
                    remainingItems.append(item)
                    continue
                }

                if restoredPaths.contains(item.path) {
                    continue
                }
                if failedPaths.contains(item.path) {
                    remainingItems.append(item)
                    continue
                }

                do {
                    try vault.restoreDesktopItem(vaultPath: item.path, originalDesktopPath: originalDesktopPath)
                    restoredPaths.insert(item.path)
                } catch {
                    NSLog("Failed to restore desktop item \(item.path): \(error)")
                    failedPaths.insert(item.path)
                    errors.append(error)
                    remainingItems.append(item)
                }
            }
            shelves[shelfIndex].items = remainingItems
        }

        save()
        syncWindows()

        if !errors.isEmpty {
            presentVaultErrorAlert(
                title: "一部のファイルをデスクトップに戻せませんでした",
                errors: errors
            )
        }
    }

    private func existingOriginalDesktopPath(forVaultPath vaultPath: String) -> String? {
        for shelf in shelves {
            if let match = shelf.items.first(where: { $0.path == vaultPath && $0.originalDesktopPath != nil }) {
                return match.originalDesktopPath
            }
        }
        return nil
    }

    private func isPathReferencedElsewhere(_ path: String, excludingShelfId: UUID, excludingItemId: UUID) -> Bool {
        for shelf in shelves {
            for item in shelf.items {
                if shelf.id == excludingShelfId && item.id == excludingItemId {
                    continue
                }
                if item.path == path {
                    return true
                }
            }
        }
        return false
    }

    private func presentVaultErrorAlert(title: String, errors: [Error]) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        let details = errors.prefix(5).map(\.localizedDescription).joined(separator: "\n")
        let suffix = errors.count > 5 ? "\n…ほか \(errors.count - 5) 件" : ""
        alert.informativeText = details + suffix + "\n\nデスクトップフォルダへのアクセス権限（システム設定 → プライバシーとセキュリティ → ファイルおよびフォルダ）もご確認ください。"
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    func setAllShelvesLocked(_ locked: Bool) {
        for idx in shelves.indices {
            shelves[idx].isLocked = locked
        }
        save()
        syncWindows()
    }

    func toggleAllShelvesVisibility() {
        allShelvesHidden.toggle()
        syncWindows()
    }
}
