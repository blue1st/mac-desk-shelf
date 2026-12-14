import AppKit
import SwiftUI

final class DesktopShelfPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class ShelfWindowController: NSWindowController, NSWindowDelegate {
    let shelfId: UUID
    private unowned let store: ShelfStore
    private var isProgrammaticFrameUpdate = false

    init(shelfId: UUID, store: ShelfStore) {
        self.shelfId = shelfId
        self.store = store

        let initialRect = store.shelf(for: shelfId)?.frame.nsRect ?? NSRect(x: 200, y: 200, width: 320, height: 250)

        let panel = DesktopShelfPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        // Pin to the desktop layer (above desktop icons, below normal app windows)
        let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
        panel.level = NSWindow.Level(rawValue: desktopLevel)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 190, height: 38)

        super.init(window: panel)
        panel.delegate = self

        let rootView = ShelfContentView(shelfId: shelfId, store: store)
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = initialRect
        hostingView.autoresizingMask = [.width, .height]
        panel.contentView = hostingView
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func destroyWindow() {
        guard let panel = window else { return }
        isProgrammaticFrameUpdate = true
        panel.delegate = nil
        if let childWindows = panel.childWindows {
            for child in childWindows {
                panel.removeChildWindow(child)
                child.orderOut(nil)
                child.close()
            }
        }
        panel.contentView = nil
        panel.orderOut(nil)
        panel.close()
        self.window = nil
    }

    func update(with shelf: ShelfModel, hidden: Bool) {
        guard let panel = window as? DesktopShelfPanel else { return }

        // Only movable if not locked
        panel.isMovableByWindowBackground = !shelf.isLocked

        if shelf.isCollapsed {
            panel.minSize = NSSize(width: 190, height: 38)
            panel.maxSize = NSSize(width: 2000, height: 38)
        } else if shelf.isLocked {
            panel.minSize = shelf.frame.nsRect.size
            panel.maxSize = shelf.frame.nsRect.size
        } else {
            panel.minSize = NSSize(width: 190, height: 120)
            panel.maxSize = NSSize(width: 2000, height: 2000)
        }

        let targetRect = shelf.frame.nsRect
        if panel.frame != targetRect {
            isProgrammaticFrameUpdate = true
            panel.setFrame(targetRect, display: true)
            isProgrammaticFrameUpdate = false
        }

        if hidden {
            panel.orderOut(nil)
        } else if !panel.isVisible {
            panel.orderFront(nil)
        }
    }

    func animateFrame(to rect: NSRect, shelf: ShelfModel) {
        guard let panel = window as? DesktopShelfPanel else { return }
        isProgrammaticFrameUpdate = true
        if shelf.isCollapsed {
            panel.minSize = NSSize(width: 190, height: 38)
            panel.maxSize = NSSize(width: 2000, height: 38)
        } else if shelf.isLocked {
            panel.minSize = rect.size
            panel.maxSize = rect.size
        } else {
            panel.minSize = NSSize(width: 190, height: 120)
            panel.maxSize = NSSize(width: 2000, height: 2000)
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(rect, display: true)
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                self?.isProgrammaticFrameUpdate = false
            }
        })
    }

    func windowDidMove(_ notification: Notification) {
        guard !isProgrammaticFrameUpdate, let panel = window else { return }
        if let shelf = store.shelf(for: shelfId), shelf.isLocked {
            isProgrammaticFrameUpdate = true
            panel.setFrame(shelf.frame.nsRect, display: true)
            isProgrammaticFrameUpdate = false
            return
        }
        store.updateShelfFrameFromWindow(shelfId, newFrame: panel.frame)
    }

    func windowDidResize(_ notification: Notification) {
        guard !isProgrammaticFrameUpdate, let panel = window else { return }
        if let shelf = store.shelf(for: shelfId), shelf.isLocked {
            return
        }
        store.updateShelfFrameFromWindow(shelfId, newFrame: panel.frame)
    }
}
