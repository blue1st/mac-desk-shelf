import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Helper NSViewRepresentable that triggers native window dragging on mouseDown
struct HeaderWindowDragHandle: NSViewRepresentable {
    var isEnabled: Bool
    var onDoubleClick: () -> Void
    var onDragFinished: (NSRect) -> Void

    func makeNSView(context: Context) -> DragHandleNSView {
        let view = DragHandleNSView()
        view.isEnabled = isEnabled
        view.onDoubleClick = onDoubleClick
        view.onDragFinished = onDragFinished
        return view
    }

    func updateNSView(_ nsView: DragHandleNSView, context: Context) {
        nsView.isEnabled = isEnabled
        nsView.onDoubleClick = onDoubleClick
        nsView.onDragFinished = onDragFinished
    }

    final class DragHandleNSView: NSView {
        var isEnabled: Bool = true
        var onDoubleClick: (() -> Void)?
        var onDragFinished: ((NSRect) -> Void)?

        override var mouseDownCanMoveWindow: Bool { isEnabled }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                onDoubleClick?()
                return
            }
            guard isEnabled, let window = self.window else { return }

            let startFrame = window.frame
            let startMouse = NSEvent.mouseLocation

            while let nextEvent = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
                if nextEvent.type == .leftMouseDragged {
                    let currentMouse = NSEvent.mouseLocation
                    let dx = currentMouse.x - startMouse.x
                    let dy = currentMouse.y - startMouse.y
                    var newOrigin = NSPoint(x: startFrame.origin.x + dx, y: startFrame.origin.y + dy)

                    // Optional magnetic edge snapping (12pt threshold) against the display under the dragged shelf
                    let proposedCenter = NSPoint(
                        x: newOrigin.x + startFrame.width / 2,
                        y: newOrigin.y + startFrame.height / 2
                    )
                    let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(proposedCenter) })
                        ?? window.screen
                        ?? NSScreen.main
                    if let screenFrame = targetScreen?.visibleFrame {
                        let snapThreshold: CGFloat = 12
                        if abs(newOrigin.x - screenFrame.minX) < snapThreshold {
                            newOrigin.x = screenFrame.minX
                        } else if abs((newOrigin.x + startFrame.width) - screenFrame.maxX) < snapThreshold {
                            newOrigin.x = screenFrame.maxX - startFrame.width
                        }
                        if abs(newOrigin.y - screenFrame.minY) < snapThreshold {
                            newOrigin.y = screenFrame.minY
                        } else if abs((newOrigin.y + startFrame.height) - screenFrame.maxY) < snapThreshold {
                            newOrigin.y = screenFrame.maxY - startFrame.height
                        }
                    }

                    window.setFrameOrigin(newOrigin)
                } else if nextEvent.type == .leftMouseUp {
                    onDragFinished?(window.frame)
                    break
                }
            }
        }
    }
}

/// Helper NSViewRepresentable for resizing the borderless panel from bottom-right / edges
struct CornerResizeHandle: NSViewRepresentable {
    enum Corner {
        case bottomRight
        case bottomLeft
        case rightEdge
        case bottomEdge
    }

    var corner: Corner
    var isEnabled: Bool
    var minSize: NSSize = NSSize(width: 190, height: 120)
    var onResizeFinished: (NSRect) -> Void

    func makeNSView(context: Context) -> ResizeHandleNSView {
        let view = ResizeHandleNSView()
        view.corner = corner
        view.isEnabled = isEnabled
        view.minSize = minSize
        view.onResizeFinished = onResizeFinished
        return view
    }

    func updateNSView(_ nsView: ResizeHandleNSView, context: Context) {
        nsView.corner = corner
        nsView.isEnabled = isEnabled
        nsView.minSize = minSize
        nsView.onResizeFinished = onResizeFinished
        nsView.window?.invalidateCursorRects(for: nsView)
    }

    final class ResizeHandleNSView: NSView {
        var corner: Corner = .bottomRight
        var isEnabled: Bool = true
        var minSize: NSSize = NSSize(width: 190, height: 120)
        var onResizeFinished: ((NSRect) -> Void)?

        override var mouseDownCanMoveWindow: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        override func resetCursorRects() {
            super.resetCursorRects()
            guard isEnabled else { return }
            let cursor: NSCursor
            switch corner {
            case .rightEdge:
                cursor = .resizeLeftRight
            case .bottomEdge:
                cursor = .resizeUpDown
            case .bottomRight, .bottomLeft:
                cursor = .crosshair
            }
            addCursorRect(bounds, cursor: cursor)
        }

        override func mouseDown(with event: NSEvent) {
            guard isEnabled, let window = self.window else { return }
            let startFrame = window.frame
            let startMouse = NSEvent.mouseLocation

            while let nextEvent = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
                if nextEvent.type == .leftMouseDragged {
                    let currentMouse = NSEvent.mouseLocation
                    let dx = currentMouse.x - startMouse.x
                    let dy = currentMouse.y - startMouse.y

                    var newFrame = startFrame

                    switch corner {
                    case .rightEdge:
                        newFrame.size.width = max(minSize.width, startFrame.width + dx)

                    case .bottomEdge:
                        let proposedHeight = max(minSize.height, startFrame.height - dy)
                        let heightDelta = proposedHeight - startFrame.height
                        newFrame.origin.y = startFrame.origin.y - heightDelta
                        newFrame.size.height = proposedHeight

                    case .bottomRight:
                        newFrame.size.width = max(minSize.width, startFrame.width + dx)
                        let proposedHeight = max(minSize.height, startFrame.height - dy)
                        let heightDelta = proposedHeight - startFrame.height
                        newFrame.origin.y = startFrame.origin.y - heightDelta
                        newFrame.size.height = proposedHeight

                    case .bottomLeft:
                        let proposedWidth = max(minSize.width, startFrame.width - dx)
                        let widthDelta = proposedWidth - startFrame.width
                        newFrame.origin.x = startFrame.origin.x - widthDelta
                        newFrame.size.width = proposedWidth

                        let proposedHeight = max(minSize.height, startFrame.height - dy)
                        let heightDelta = proposedHeight - startFrame.height
                        newFrame.origin.y = startFrame.origin.y - heightDelta
                        newFrame.size.height = proposedHeight
                    }

                    window.setFrame(newFrame, display: true)
                } else if nextEvent.type == .leftMouseUp {
                    onResizeFinished?(window.frame)
                    break
                }
            }
        }
    }
}

struct ShelfContentView: View {
    let shelfId: UUID
    @ObservedObject var store: ShelfStore

    @State private var isEditingTitle = false
    @State private var draftTitle = ""
    @State private var isDropTargeted = false
    @State private var showCustomizePopover = false
    @State private var hoveredItemId: UUID?
    @State private var isHoveringShelf = false

    private var shelf: ShelfModel? {
        store.shelf(for: shelfId)
    }

    var body: some View {
        if let shelf {
            let textColor: Color = shelf.themeColor.isLight ? .black.opacity(0.85) : .white
            let secondaryTextColor: Color = shelf.themeColor.isLight ? .black.opacity(0.55) : .white.opacity(0.65)
            let borderColor: Color = isDropTargeted
                ? Color.accentColor
                : (shelf.themeColor.isLight ? Color.black.opacity(0.18) : Color.white.opacity(0.18))

            ZStack(alignment: .bottomTrailing) {
                VStack(spacing: 0) {
                    headerView(shelf: shelf, textColor: textColor, secondaryTextColor: secondaryTextColor)

                    if !shelf.isCollapsed {
                        Divider()
                            .overlay(shelf.themeColor.isLight ? Color.black.opacity(0.1) : Color.white.opacity(0.12))

                        bodyGridView(shelf: shelf, textColor: textColor, secondaryTextColor: secondaryTextColor)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(nsColor: shelf.themeColor.nsColor).opacity(shelf.opacity))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: isDropTargeted ? 2.5 : 1.0)
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                if !shelf.isLocked && !shelf.isCollapsed {
                    resizeHandlesOverlay(shelf: shelf, secondaryTextColor: secondaryTextColor)
                }
            }
            .onHover { hovering in
                isHoveringShelf = hovering
            }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers: providers)
            }
            .contextMenu {
                shelfContextMenu(shelf: shelf)
            }
        }
    }

    @ViewBuilder
    private func resizeHandlesOverlay(shelf: ShelfModel, secondaryTextColor: Color) -> some View {
        ZStack {
            HStack {
                Spacer()
                CornerResizeHandle(
                    corner: .rightEdge,
                    isEnabled: !shelf.isLocked,
                    onResizeFinished: { newRect in
                        store.updateShelfFrameFromWindow(shelf.id, newFrame: newRect)
                    }
                )
                .frame(width: 7)
                .padding(.vertical, 16)
            }

            VStack {
                Spacer()
                CornerResizeHandle(
                    corner: .bottomEdge,
                    isEnabled: !shelf.isLocked,
                    onResizeFinished: { newRect in
                        store.updateShelfFrameFromWindow(shelf.id, newFrame: newRect)
                    }
                )
                .frame(height: 7)
                .padding(.horizontal, 16)
            }

            VStack {
                Spacer()
                HStack {
                    CornerResizeHandle(
                        corner: .bottomLeft,
                        isEnabled: !shelf.isLocked,
                        onResizeFinished: { newRect in
                            store.updateShelfFrameFromWindow(shelf.id, newFrame: newRect)
                        }
                    )
                    .frame(width: 16, height: 16)
                    Spacer()
                }
            }

            VStack {
                Spacer()
                HStack {
                    Spacer()
                    ZStack(alignment: .bottomTrailing) {
                        ResizeGripIndicator(color: secondaryTextColor.opacity(isHoveringShelf ? 0.85 : 0.35))
                            .frame(width: 14, height: 14)
                            .padding(4)

                        CornerResizeHandle(
                            corner: .bottomRight,
                            isEnabled: !shelf.isLocked,
                            onResizeFinished: { newRect in
                                store.updateShelfFrameFromWindow(shelf.id, newFrame: newRect)
                            }
                        )
                        .frame(width: 20, height: 20)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func headerView(shelf: ShelfModel, textColor: Color, secondaryTextColor: Color) -> some View {
        HStack(spacing: 8) {
            Button {
                store.toggleCollapse(shelf.id)
            } label: {
                Image(systemName: shelf.isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(secondaryTextColor)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(shelf.isCollapsed ? "展開する" : "折りたたむ")

            if isEditingTitle {
                TextField("タイトル", text: $draftTitle, onCommit: {
                    commitTitleEdit()
                })
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(textColor)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.25))
                .cornerRadius(4)
            } else {
                ZStack(alignment: .leading) {
                    HStack(spacing: 6) {
                        Text(shelf.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(textColor)
                            .lineLimit(1)

                        Spacer(minLength: 4)
                    }

                    HeaderWindowDragHandle(
                        isEnabled: !shelf.isLocked,
                        onDoubleClick: {
                            store.toggleCollapse(shelf.id)
                        },
                        onDragFinished: { newFrame in
                            store.updateShelfFrameFromWindow(shelf.id, newFrame: newFrame)
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .help(shelf.isLocked ? "ロック中（右の鍵アイコンで解除）" : "ドラッグして移動 / ダブルクリックで折りたたみ")
            }

            Text("\(shelf.items.count)")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(secondaryTextColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(
                    Capsule()
                        .fill(shelf.themeColor.isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.12))
                )

            // Add file/folder button
            Button {
                promptAddFiles()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(secondaryTextColor)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("ファイル・フォルダ・アプリを追加")

            // Lock / Unlock position button
            Button {
                store.updateShelf(shelf.id) { $0.isLocked.toggle() }
            } label: {
                Image(systemName: shelf.isLocked ? "lock.fill" : "lock.open")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(shelf.isLocked ? Color.orange : secondaryTextColor)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(shelf.isLocked ? "位置ロック中（クリックで解除）" : "位置を固定（ロック）する")

            // Customize popover button
            Button {
                draftTitle = shelf.title
                showCustomizePopover.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(secondaryTextColor)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("シェルフのデザイン・設定")
            .popover(isPresented: $showCustomizePopover, arrowEdge: .bottom) {
                customizePopoverView(shelf: shelf)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
    }

    @ViewBuilder
    private func bodyGridView(shelf: ShelfModel, textColor: Color, secondaryTextColor: Color) -> some View {
        if shelf.items.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "plus.rectangle.on.folder")
                    .font(.system(size: 26, weight: .light))
                    .foregroundColor(secondaryTextColor)
                Text("ここにファイル・フォルダ・アプリをドロップ")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(secondaryTextColor)
                    .multilineTextAlignment(.center)
                Button("選択して追加...") {
                    promptAddFiles()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(16)
        } else {
            let cellWidth = max(76, shelf.iconSize + 34)
            let columns = [GridItem(.adaptive(minimum: cellWidth, maximum: cellWidth + 24), spacing: 8)]

            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                    ForEach(shelf.items) { item in
                        ShelfIconCell(
                            item: item,
                            iconSize: shelf.iconSize,
                            textColor: textColor,
                            isHovered: hoveredItemId == item.id,
                            onOpen: {
                                openItem(item)
                            },
                            onRevealInFinder: {
                                revealInFinder(item)
                            },
                            onRemove: {
                                store.removeItem(from: shelf.id, itemId: item.id)
                            }
                        )
                        .onHover { hovering in
                            hoveredItemId = hovering ? item.id : nil
                        }
                    }
                }
                .padding(12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func customizePopoverView(shelf: ShelfModel) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("シェルフのカスタマイズ")
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Text("タイトル")
                    .font(.caption)
                    .foregroundColor(.secondary)
                HStack {
                    TextField("シェルフ名", text: Binding(
                        get: { shelf.title },
                        set: { newVal in
                            store.updateShelf(shelf.id) { $0.title = newVal }
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("テーマカラー")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Picker("カラー", selection: Binding(
                    get: { shelf.themeColor },
                    set: { newColor in
                        store.updateShelf(shelf.id) { $0.themeColor = newColor }
                    }
                )) {
                    ForEach(ShelfThemeColor.allCases) { color in
                        Text(color.label).tag(color)
                    }
                }
                .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("背景の不透明度")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(Int(shelf.opacity * 100))%")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                Slider(value: Binding(
                    get: { shelf.opacity },
                    set: { newOpacity in
                        store.updateShelf(shelf.id) { $0.opacity = newOpacity }
                    }
                ), in: 0.15...0.95)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("アイコンサイズ")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(Int(shelf.iconSize)) px")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                Slider(value: Binding(
                    get: { shelf.iconSize },
                    set: { newSize in
                        store.updateShelf(shelf.id) { $0.iconSize = newSize }
                    }
                ), in: 32...72, step: 4)
            }

            Toggle("位置・サイズを固定（ロック）", isOn: Binding(
                get: { shelf.isLocked },
                set: { locked in
                    store.updateShelf(shelf.id) { $0.isLocked = locked }
                }
            ))
            .font(.subheadline)

            Divider()

            HStack {
                Button(role: .destructive) {
                    let targetId = shelf.id
                    showCustomizePopover = false
                    DispatchQueue.main.async {
                        store.deleteShelf(id: targetId)
                    }
                } label: {
                    Label("このシェルフを削除", systemImage: "trash")
                }
                Spacer()
                Button("閉じる") {
                    showCustomizePopover = false
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 260)
    }

    @ViewBuilder
    private func shelfContextMenu(shelf: ShelfModel) -> some View {
        Button("ファイル・フォルダを追加...") {
            promptAddFiles()
        }
        Button(shelf.isLocked ? "位置ロックを解除" : "位置を固定（ロック）") {
            store.updateShelf(shelf.id) { $0.isLocked.toggle() }
        }
        Button(shelf.isCollapsed ? "シェルフを展開する" : "シェルフを折りたたむ") {
            store.toggleCollapse(shelf.id)
        }
        Button("タイトルを変更...") {
            draftTitle = shelf.title
            isEditingTitle = true
        }
        Divider()
        Button("新規シェルフを作成") {
            store.createNewShelf()
        }
        Divider()
        Button("このシェルフを削除", role: .destructive) {
            store.deleteShelf(id: shelf.id)
        }
    }

    private func commitTitleEdit() {
        let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            store.updateShelf(shelfId) { $0.title = trimmed }
        }
        isEditingTitle = false
    }

    private func promptAddFiles() {
        let panel = NSOpenPanel()
        panel.title = "シェルフに登録するファイル・フォルダ・アプリを選択"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        if panel.runModal() == .OK {
            store.addItems(to: shelfId, urls: panel.urls)
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard !fileProviders.isEmpty else { return false }

        let group = DispatchGroup()
        let collector = DroppedURLCollector()

        for provider in fileProviders {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                var resolvedURL: URL?
                if let data = item as? Data {
                    resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    resolvedURL = url
                }
                if let url = resolvedURL {
                    let filePathURL = (url as NSURL).filePathURL ?? url
                    collector.append(filePathURL)
                }
            }
        }

        let targetShelfId = shelfId
        let targetStore = store
        group.notify(queue: .main) {
            let urls = collector.snapshot()
            guard !urls.isEmpty else { return }
            Task { @MainActor in
                targetStore.addItems(to: targetShelfId, urls: urls)
            }
        }

        return true
    }

    private func openItem(_ item: ShelfItem) {
        let url = item.url
        if item.exists {
            NSWorkspace.shared.open(url)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "項目が見つかりません"
            alert.informativeText = "「\(item.displayName)」(\(item.path)) は移動または削除された可能性があります。シェルフから登録解除しますか？"
            alert.addButton(withTitle: "登録解除")
            alert.addButton(withTitle: "キャンセル")
            if alert.runModal() == .alertFirstButtonReturn {
                store.removeItem(from: shelfId, itemId: item.id)
            }
        }
    }

    private func revealInFinder(_ item: ShelfItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }
}

private final class DroppedURLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    func append(_ url: URL) {
        lock.lock()
        urls.append(url)
        lock.unlock()
    }

    func snapshot() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return urls
    }
}

/// Subtle diagonal lines indicator in the bottom-right corner when unlocked
struct ResizeGripIndicator: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            var path = Path()
            let offsets: [CGFloat] = [4, 8, 12]
            for offset in offsets {
                path.move(to: CGPoint(x: size.width - offset, y: size.height))
                path.addLine(to: CGPoint(x: size.width, y: size.height - offset))
            }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }
        .allowsHitTesting(false)
    }
}

struct ShelfIconCell: View {
    let item: ShelfItem
    let iconSize: Double
    let textColor: Color
    let isHovered: Bool
    let onOpen: () -> Void
    let onRevealInFinder: () -> Void
    let onRemove: () -> Void

    private var iconImage: NSImage {
        let img = NSWorkspace.shared.icon(forFile: item.path)
        img.size = NSSize(width: iconSize, height: iconSize)
        return img
    }

    private var tooltipText: String {
        if item.isEvacuatedDesktopItem {
            return "\(item.displayName)\nデスクトップから退避中（外すとデスクトップに戻ります）\n\(item.path)"
        }
        return item.path
    }

    var body: some View {
        VStack(spacing: 5) {
            ZStack(alignment: .topTrailing) {
                Image(nsImage: iconImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: iconSize, height: iconSize)
                    .opacity(item.exists ? 1.0 : 0.45)

                if !item.exists {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.yellow)
                }
            }

            Text(item.displayName)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(textColor)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(height: 28, alignment: .top)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovered ? Color.white.opacity(0.16) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            onOpen()
        }
        .help(tooltipText)
        .contextMenu {
            Button("開く") {
                onOpen()
            }
            Button("Finderで表示") {
                onRevealInFinder()
            }
            Button("パスをコピー") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.path, forType: .string)
            }
            Divider()
            Button(
                item.isEvacuatedDesktopItem ? "シェルフから外す（デスクトップに戻す）" : "シェルフから登録解除",
                role: .destructive
            ) {
                onRemove()
            }
        }
    }
}
