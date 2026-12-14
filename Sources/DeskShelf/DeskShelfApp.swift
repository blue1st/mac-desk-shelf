import SwiftUI
import AppKit

@main
struct DeskShelfApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var store = ShelfStore.shared
    @StateObject private var launchAtLogin = LaunchAtLoginManager.shared
    @StateObject private var updateChecker = UpdateChecker.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarContentView(
                store: store,
                launchAtLogin: launchAtLogin,
                updateChecker: updateChecker
            )
        } label: {
            if updateChecker.shouldShowMenuBarUpdateBadge {
                Image(systemName: "square.grid.2x2")
                Text("↑")
            } else {
                Image(systemName: "square.grid.2x2")
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Keep out of the Dock; run purely as a desktop/menu-bar resident app
        NSApp.setActivationPolicy(.accessory)
        _ = ShelfStore.shared
        UpdateChecker.shared.start()
    }
}

struct MenuBarContentView: View {
    @ObservedObject var store: ShelfStore
    @ObservedObject var launchAtLogin: LaunchAtLoginManager
    @ObservedObject var updateChecker: UpdateChecker

    var body: some View {
        if let update = updateChecker.availableUpdate {
            Button {
                updateChecker.presentAvailableUpdateAlert()
            } label: {
                Label(
                    "アップデートがあります (v\(update.displayVersion))",
                    systemImage: "arrow.down.circle.fill"
                )
            }

            Divider()
        }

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
                    let isAutoParked = store.autoParkedShelfIDs.contains(shelf.id)
                    let menuTitle = isAutoParked ? "\(shelf.title)（一時退避中）" : shelf.title
                    Menu(menuTitle) {
                        Button(shelf.isLocked ? "ロック解除" : "位置をロック") {
                            store.updateShelf(shelf.id) { $0.isLocked.toggle() }
                        }
                        Button(shelf.isCollapsed ? "展開する" : "折りたたむ") {
                            store.toggleCollapse(shelf.id)
                        }
                        Button("メイン画面に移動") {
                            store.bringShelfToMainScreen(id: shelf.id)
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

        Menu("ディスプレイ配置") {
            Text("現在: \(store.currentDisplayConfig.summary)")

            if !store.autoParkedShelfIDs.isEmpty {
                Text("サブ画面のシェルフ \(store.autoParkedShelfIDs.count) 件を一時退避中")
            }

            Divider()

            Button {
                store.restoreSavedLayoutForCurrentDisplays(animated: true)
            } label: {
                Label("保存済みの配置に復元", systemImage: "arrow.counterclockwise")
            }
            .disabled(!store.hasSavedLayoutForCurrentDisplays)

            Button {
                store.saveCurrentLayoutForCurrentDisplays()
            } label: {
                Label("現在の配置をこの構成に記憶", systemImage: "square.and.arrow.down")
            }
            .disabled(store.shelves.isEmpty)

            Divider()

            Toggle(isOn: $store.autoRestoreDisplayLayouts) {
                Label("ディスプレイ変更時に位置を自動復元", systemImage: "display.2")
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

        Toggle(isOn: $updateChecker.autoCheckEnabled) {
            Label("アップデートを自動でチェック（1日ごと）", systemImage: "arrow.triangle.2.circlepath")
        }

        Button {
            updateChecker.checkNowManually()
        } label: {
            Label(
                updateChecker.isChecking ? "アップデートを確認中..." : "今すぐアップデートを確認...",
                systemImage: "arrow.down.circle"
            )
        }
        .disabled(updateChecker.isChecking)

        Text("バージョン v\(updateChecker.currentVersion)")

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
