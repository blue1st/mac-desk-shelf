import AppKit
import SwiftUI

final class DesktopShelfPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// True while a left-mouse interaction (drag/resize) on this panel is in progress.
    /// Used to distinguish genuine user window moves from OS-initiated moves during display attach/detach or wake.
    private(set) var isHandlingMouseDrag = false
    /// Set by the controller whenever a programmatic frame change occurs during mouse handling (e.g. clicking collapse).
    var didProgrammaticFrameChangeDuringEvent = false
    /// Invoked once when a user mouse interaction finishes having changed the panel frame.
    var onUserInteractionFrameChange: ((NSRect) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            let frameBefore = self.frame
            isHandlingMouseDrag = true
            didProgrammaticFrameChangeDuringEvent = false
            super.sendEvent(event)
            isHandlingMouseDrag = false
            let wasProgrammatic = didProgrammaticFrameChangeDuringEvent
            didProgrammaticFrameChangeDuringEvent = false
            if !wasProgrammatic && self.frame != frameBefore {
                onUserInteractionFrameChange?(self.frame)
            }
        } else {
            super.sendEvent(event)
        }
    }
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
        panel.onUserInteractionFrameChange = { [weak self] finalFrame in
            guard let self else { return }
            guard let shelf = self.store.shelf(for: self.shelfId), !shelf.isLocked else { return }
            self.store.updateShelfFrameFromWindow(self.shelfId, newFrame: finalFrame)
        }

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

    var isUserInteracting: Bool {
        (window as? DesktopShelfPanel)?.isHandlingMouseDrag ?? false
    }

    func destroyWindow() {
        guard let panel = window else { return }
        isProgrammaticFrameUpdate = true
        if let shelfPanel = panel as? DesktopShelfPanel {
            shelfPanel.onUserInteractionFrameChange = nil
        }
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

        let targetRect = shelf.frame.nsRect
        applySizeConstraints(on: panel, shelf: shelf, targetSize: targetRect.size)

        if !framesApproximatelyEqual(panel.frame, targetRect) {
            isProgrammaticFrameUpdate = true
            if panel.isHandlingMouseDrag {
                panel.didProgrammaticFrameChangeDuringEvent = true
            }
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
        if panel.isHandlingMouseDrag {
            panel.didProgrammaticFrameChangeDuringEvent = true
        }
        applySizeConstraints(on: panel, shelf: shelf, targetSize: rect.size)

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

    /// Re-asserts the shelf's expected frame if macOS WindowServer shifted it without user interaction.
    func enforceFrameIfDrifted(with shelf: ShelfModel, hidden: Bool) {
        guard let panel = window as? DesktopShelfPanel,
              !panel.isHandlingMouseDrag,
              !isProgrammaticFrameUpdate else {
            return
        }
        let targetRect = shelf.frame.nsRect
        if !framesApproximatelyEqual(panel.frame, targetRect) {
            update(with: shelf, hidden: hidden)
        }
    }

    private func applySizeConstraints(on panel: DesktopShelfPanel, shelf: ShelfModel, targetSize: NSSize) {
        if shelf.isCollapsed {
            panel.minSize = NSSize(width: 190, height: 38)
            panel.maxSize = NSSize(width: 2000, height: 38)
        } else if shelf.isLocked {
            panel.minSize = targetSize
            panel.maxSize = targetSize
        } else {
            panel.minSize = NSSize(width: 190, height: 120)
            panel.maxSize = NSSize(width: 2000, height: 2000)
        }
    }

    private func framesApproximatelyEqual(_ lhs: NSRect, _ rhs: NSRect) -> Bool {
        abs(lhs.origin.x - rhs.origin.x) < 0.5
            && abs(lhs.origin.y - rhs.origin.y) < 0.5
            && abs(lhs.size.width - rhs.size.width) < 0.5
            && abs(lhs.size.height - rhs.size.height) < 0.5
    }

    func windowDidMove(_ notification: Notification) {
        guard !isProgrammaticFrameUpdate, let panel = window as? DesktopShelfPanel else { return }

        // Ignore OS-initiated moves (e.g. display unplug/replug, sleep/wake) so saved display layouts are never corrupted.
        if !panel.isHandlingMouseDrag {
            if !store.isDisplayTransitionInProgress,
               store.isCurrentDisplayConfigStable(),
               let shelf = store.shelf(for: shelfId),
               shelf.isLocked {
                isProgrammaticFrameUpdate = true
                panel.setFrame(shelf.frame.nsRect, display: true)
                isProgrammaticFrameUpdate = false
            }
            return
        }

        if let shelf = store.shelf(for: shelfId), shelf.isLocked {
            isProgrammaticFrameUpdate = true
            panel.didProgrammaticFrameChangeDuringEvent = true
            panel.setFrame(shelf.frame.nsRect, display: true)
            isProgrammaticFrameUpdate = false
        }
    }

    func windowDidResize(_ notification: Notification) {
        guard !isProgrammaticFrameUpdate, let panel = window as? DesktopShelfPanel else { return }
        guard panel.isHandlingMouseDrag else { return }

        if let shelf = store.shelf(for: shelfId), shelf.isLocked {
            isProgrammaticFrameUpdate = true
            panel.didProgrammaticFrameChangeDuringEvent = true
            panel.setFrame(shelf.frame.nsRect, display: true)
            isProgrammaticFrameUpdate = false
        }
    }
}
