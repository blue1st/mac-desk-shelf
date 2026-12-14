import SwiftUI
import AppKit

@main
struct DeskShelfApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var store = ShelfStore.shared
    @StateObject private var launchAtLogin = LaunchAtLoginManager.shared

    var body: some Scene {
        MenuBarExtra("DeskShelf", systemImage: "square.grid.2x2") {
            MenuBarContentView(store: store, launchAtLogin: launchAtLogin)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Keep out of the Dock; run purely as a desktop/menu-bar resident app
        NSApp.setActivationPolicy(.accessory)
        _ = ShelfStore.shared
    }
}

struct MenuBarContentView: View {
    @ObservedObject var store: ShelfStore
    @ObservedObject var launchAtLogin: LaunchAtLoginManager

    var body: some View {
        Button {
            store.createNewShelf()
        } label: {
            Label("新規シェルフを作成", systemImage: "plus.rectangle.on.rectangle")
        }

        Button {
            store.toggleAllShelvesVisibility()
        } label: {
            Label(
                store.allShelvesHidden ? "すべてのシェルフを表示する" : "すべてのシェルフを一時非表示",
                systemImage: store.allShelvesHidden ? "eye" : "eye.slash"
            )
        }

        Divider()

        let allLocked = !store.shelves.isEmpty && store.shelves.allSatisfy(\.isLocked)
        Button {
            store.setAllShelvesLocked(!allLocked)
        } label: {
            Label(
                allLocked ? "すべてのシェルフのロックを解除" : "すべてのシェルフを位置ロック",
                systemImage: allLocked ? "lock.open" : "lock.fill"
            )
        }

        if !store.shelves.isEmpty {
            Divider()
            Menu("シェルフ一覧 (\(store.shelves.count))") {
                ForEach(store.shelves) { shelf in
                    Menu(shelf.title) {
                        Button(shelf.isLocked ? "ロック解除" : "位置をロック") {
                            store.updateShelf(shelf.id) { $0.isLocked.toggle() }
                        }
                        Button(shelf.isCollapsed ? "展開する" : "折りたたむ") {
                            store.toggleCollapse(shelf.id)
                        }
                        Divider()
                        Button("削除", role: .destructive) {
                            store.deleteShelf(id: shelf.id)
                        }
                    }
                }
            }
        }

        Divider()

        let evacuatedCount = store.evacuatedDesktopItemCount
        Button {
            confirmRestoreAllDesktopItems(count: evacuatedCount)
        } label: {
            Label(
                evacuatedCount > 0
                    ? "退避中のデスクトップ項目をすべて戻す (\(evacuatedCount))"
                    : "退避中のデスクトップ項目はありません",
                systemImage: "arrow.uturn.backward.circle"
            )
        }
        .disabled(evacuatedCount == 0)

        Button {
            DesktopVaultManager.shared.revealVaultInFinder()
        } label: {
            Label("退避フォルダをFinderで表示", systemImage: "folder.badge.gearshape")
        }

        Divider()

        Toggle(isOn: Binding(
            get: { launchAtLogin.isEnabled },
            set: { newValue in
                launchAtLogin.setEnabled(newValue)
            }
        )) {
            Label("ログイン時に自動起動（常駐）", systemImage: "power")
        }

        Divider()

        Button("DeskShelf を終了") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    @MainActor
    private func confirmRestoreAllDesktopItems(count: Int) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "退避中のデスクトップ項目をすべて元に戻しますか？"
        alert.informativeText = "\(count) 件の項目を退避フォルダ（~/\(DesktopVaultManager.vaultFolderName)）からデスクトップへ戻し、シェルフの管理下から外します。"
        alert.addButton(withTitle: "すべて戻す")
        alert.addButton(withTitle: "キャンセル")
        if alert.runModal() == .alertFirstButtonReturn {
            store.restoreAllEvacuatedDesktopItems()
        }
    }
}
