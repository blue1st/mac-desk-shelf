import Foundation
import AppKit
import CoreGraphics

/// Snapshot of a single connected display.
struct DisplayDescriptor: Equatable {
    /// Stable hardware/logical identifier for this display across reconnects.
    let key: String
    /// Localized user-facing display name (e.g. "Built-in Retina Display", "DELL U2720Q").
    let name: String
    /// Full display frame in global AppKit coordinates.
    let frame: NSRect
    /// Visible display frame excluding menu bar and Dock.
    let visibleFrame: NSRect
    /// Whether this is a built-in display.
    let isBuiltin: Bool
    /// Whether this is the primary screen (origin at (0, 0) in AppKit coordinates).
    let isPrimary: Bool
}

/// Snapshot of the full set of currently connected displays.
struct DisplayConfiguration: Equatable {
    /// Canonical signature identifying the connected set of displays.
    let key: String
    /// Connected displays in deterministic order.
    let displays: [DisplayDescriptor]

    var primaryDisplay: DisplayDescriptor? {
        displays.first(where: \.isPrimary) ?? displays.first
    }

    var summary: String {
        guard !displays.isEmpty else {
            return "ディスプレイ未検出"
        }
        let names = displays.map(\.name).joined(separator: " + ")
        return "\(displays.count)画面（\(names)）"
    }

    init(displays: [DisplayDescriptor]) {
        let sortedDisplays = displays.sorted { lhs, rhs in
            if lhs.isPrimary != rhs.isPrimary {
                return lhs.isPrimary
            }
            if lhs.key != rhs.key {
                return lhs.key < rhs.key
            }
            if lhs.frame.minX != rhs.frame.minX {
                return lhs.frame.minX < rhs.frame.minX
            }
            return lhs.frame.minY < rhs.frame.minY
        }
        self.displays = sortedDisplays
        self.key = sortedDisplays.map(\.key).sorted().joined(separator: "|")
    }

    func display(forKey key: String) -> DisplayDescriptor? {
        displays.first(where: { $0.key == key })
    }

    /// Returns the display with the largest intersection area with `rect`, or the nearest display if disjoint.
    func bestDisplay(for rect: NSRect) -> DisplayDescriptor? {
        guard !displays.isEmpty else { return nil }

        var bestIntersecting: (display: DisplayDescriptor, area: CGFloat)?
        for display in displays {
            let intersection = rect.intersection(display.frame)
            if !intersection.isNull && !intersection.isEmpty {
                let area = intersection.width * intersection.height
                if bestIntersecting == nil || area > bestIntersecting!.area {
                    bestIntersecting = (display, area)
                }
            }
        }
        if let match = bestIntersecting {
            return match.display
        }

        // Disjoint: pick the display whose frame is closest to rect's center.
        let center = NSPoint(x: rect.midX, y: rect.midY)
        return displays.min { lhs, rhs in
            squaredDistance(from: center, to: lhs.frame) < squaredDistance(from: center, to: rhs.frame)
        }
    }

    /// Returns true if the shelf's header bar and a meaningful portion of its body are visible on connected displays.
    func isRectSignificantlyVisible(_ rect: NSRect, headerHeight: CGFloat = 38) -> Bool {
        guard !displays.isEmpty, rect.width > 0, rect.height > 0 else { return false }

        let headerRect = NSRect(
            x: rect.minX,
            y: rect.maxY - min(headerHeight, rect.height),
            width: rect.width,
            height: min(headerHeight, rect.height)
        )

        var bestHeaderCoverageWidth: CGFloat = 0
        var totalVisibleArea: CGFloat = 0

        for display in displays {
            let vis = display.visibleFrame
            let bodyIntersection = rect.intersection(vis)
            if !bodyIntersection.isNull && !bodyIntersection.isEmpty {
                totalVisibleArea += bodyIntersection.width * bodyIntersection.height
            }

            let headerIntersection = headerRect.intersection(vis)
            if !headerIntersection.isNull && !headerIntersection.isEmpty,
               headerIntersection.height >= min(20, headerRect.height * 0.6) {
                bestHeaderCoverageWidth = max(bestHeaderCoverageWidth, headerIntersection.width)
            }
        }

        let requiredHeaderWidth = min(110, rect.width * 0.55)
        let totalArea = rect.width * rect.height
        return bestHeaderCoverageWidth >= requiredHeaderWidth && (totalVisibleArea / totalArea) >= 0.45
    }

    private func squaredDistance(from point: NSPoint, to rect: NSRect) -> CGFloat {
        let clampedX = min(max(point.x, rect.minX), rect.maxX)
        let clampedY = min(max(point.y, rect.minY), rect.maxY)
        let dx = point.x - clampedX
        let dy = point.y - clampedY
        return dx * dx + dy * dy
    }
}

/// Bridges live macOS `NSScreen` hardware information into `DisplayConfiguration`.
enum DisplayEnvironment {
    private static let screenNumberKey = NSDeviceDescriptionKey("NSScreenNumber")

    @MainActor
    static func currentConfiguration() -> DisplayConfiguration {
        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            return DisplayConfiguration(displays: [])
        }

        struct RawScreenEntry {
            let baseKey: String
            let name: String
            let frame: NSRect
            let visibleFrame: NSRect
            let isBuiltin: Bool
            let isPrimary: Bool
            let displayID: CGDirectDisplayID
        }

        var entries: [RawScreenEntry] = []
        entries.reserveCapacity(screens.count)

        for screen in screens {
            let displayID = (screen.deviceDescription[screenNumberKey] as? NSNumber)
                .map { CGDirectDisplayID($0.uint32Value) } ?? 0
            let isBuiltin = displayID != 0 && CGDisplayIsBuiltin(displayID) != 0
            let vendor = displayID != 0 ? CGDisplayVendorNumber(displayID) : 0
            let model = displayID != 0 ? CGDisplayModelNumber(displayID) : 0
            let serial = displayID != 0 ? CGDisplaySerialNumber(displayID) : 0
            let rawName = screen.localizedName.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = rawName.isEmpty ? (isBuiltin ? "内蔵ディスプレイ" : "外部ディスプレイ") : rawName
            let isPrimary = abs(screen.frame.origin.x) < 0.5 && abs(screen.frame.origin.y) < 0.5

            let baseKey = makeBaseKey(
                isBuiltin: isBuiltin,
                vendor: vendor,
                model: model,
                serial: serial,
                name: name,
                displayID: displayID
            )

            entries.append(
                RawScreenEntry(
                    baseKey: baseKey,
                    name: name,
                    frame: screen.frame,
                    visibleFrame: screen.visibleFrame,
                    isBuiltin: isBuiltin,
                    isPrimary: isPrimary,
                    displayID: displayID
                )
            )
        }

        // Disambiguate identical monitors (e.g. two same-model displays with serial == 0).
        let groupedByBaseKey = Dictionary(grouping: entries, by: \.baseKey)
        var descriptors: [DisplayDescriptor] = []
        descriptors.reserveCapacity(entries.count)

        for (baseKey, group) in groupedByBaseKey {
            if group.count == 1, let only = group.first {
                descriptors.append(
                    DisplayDescriptor(
                        key: baseKey,
                        name: only.name,
                        frame: only.frame,
                        visibleFrame: only.visibleFrame,
                        isBuiltin: only.isBuiltin,
                        isPrimary: only.isPrimary
                    )
                )
            } else {
                let ordered = group.sorted { lhs, rhs in
                    if lhs.frame.minX != rhs.frame.minX {
                        return lhs.frame.minX < rhs.frame.minX
                    }
                    if lhs.frame.minY != rhs.frame.minY {
                        return lhs.frame.minY < rhs.frame.minY
                    }
                    return lhs.displayID < rhs.displayID
                }
                for (index, item) in ordered.enumerated() {
                    descriptors.append(
                        DisplayDescriptor(
                            key: "\(baseKey)#\(index + 1)",
                            name: "\(item.name) (\(index + 1))",
                            frame: item.frame,
                            visibleFrame: item.visibleFrame,
                            isBuiltin: item.isBuiltin,
                            isPrimary: item.isPrimary
                        )
                    )
                }
            }
        }

        return DisplayConfiguration(displays: descriptors)
    }

    static func makeBaseKey(
        isBuiltin: Bool,
        vendor: UInt32,
        model: UInt32,
        serial: UInt32,
        name: String,
        displayID: CGDirectDisplayID
    ) -> String {
        if isBuiltin {
            return "builtin-\(vendor)-\(model)"
        }
        if vendor != 0 || model != 0 {
            if serial != 0 {
                return "ext-\(vendor)-\(model)-\(serial)"
            }
            let safeName = sanitizeKeyComponent(name)
            return "ext-\(vendor)-\(model)-\(safeName)"
        }
        let safeName = sanitizeKeyComponent(name)
        if !safeName.isEmpty {
            return "virtual-\(safeName)"
        }
        return "display-\(displayID)"
    }

    private static func sanitizeKeyComponent(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        var result = ""
        result.reserveCapacity(raw.count)
        for scalar in raw.unicodeScalars {
            if allowed.contains(scalar) {
                result.unicodeScalars.append(scalar)
            } else if scalar == " " {
                result.append("_")
            }
        }
        return result.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    }
}

/// Result of resolving a single shelf's position for a given display configuration.
struct ResolvedShelfLayout: Equatable {
    let shelfId: UUID
    let frame: NSRect
    let expandedHeight: Double
    /// True if the shelf's preferred display was disconnected and it was temporarily parked on an active display.
    let wasAutoParked: Bool
    /// True if an exact or display-matched saved placement was applied.
    let matchedSavedPlacement: Bool
}

/// Pure layout resolution engine that maps shelves across display configurations without losing saved positions.
enum DisplayLayoutResolver {
    static let collapsedBarHeight: Double = 38
    static let minWidth: Double = 190
    static let minExpandedHeight: Double = 120
    static let parkMargin: CGFloat = 20
    static let cascadeStep: CGFloat = 28

    /// Captures a display-relative placement snapshot for `frame` within `config`.
    static func makePlacement(
        frame: NSRect,
        expandedHeight: Double,
        in config: DisplayConfiguration
    ) -> ShelfDisplayPlacement? {
        guard let display = config.bestDisplay(for: frame) else { return nil }
        let vis = display.visibleFrame
        return ShelfDisplayPlacement(
            frame: CodableRect(frame),
            expandedHeight: max(minExpandedHeight, expandedHeight),
            displayKey: display.key,
            relativeX: Double(frame.minX - vis.minX),
            relativeTopOffset: Double(vis.maxY - frame.maxY),
            displayVisibleWidth: Double(vis.width),
            displayVisibleHeight: Double(vis.height)
        )
    }

    /// Reconstructs a concrete NSRect on `display` from a saved `ShelfDisplayPlacement`,
    /// preserving exact coordinates when unchanged and anchoring by top-edge if collapsed state differs.
    static func materializeFrame(
        from placement: ShelfDisplayPlacement,
        isCollapsed: Bool,
        on display: DisplayDescriptor
    ) -> (frame: NSRect, expandedHeight: Double) {
        let vis = display.visibleFrame
        let restoredExpandedHeight = max(minExpandedHeight, placement.expandedHeight)

        let targetWidth = min(max(CGFloat(minWidth), CGFloat(placement.frame.width)), max(CGFloat(minWidth), vis.width))
        let desiredHeight: CGFloat = isCollapsed
            ? CGFloat(collapsedBarHeight)
            : CGFloat(restoredExpandedHeight)
        let targetHeight = min(desiredHeight, max(CGFloat(collapsedBarHeight), vis.height))

        let rawX = vis.minX + CGFloat(placement.relativeX)
        let rawTop = vis.maxY - CGFloat(placement.relativeTopOffset)

        let maxX = max(vis.minX, vis.maxX - targetWidth)
        let clampedX = min(max(rawX, vis.minX), maxX)

        let minTop = min(vis.maxY, vis.minY + targetHeight)
        let clampedTop = min(max(rawTop, minTop), vis.maxY)
        let clampedY = clampedTop - targetHeight

        let rect = NSRect(x: clampedX, y: clampedY, width: targetWidth, height: targetHeight)
        return (rect, restoredExpandedHeight)
    }

    /// Reconciles all shelves for a target `DisplayConfiguration` in two passes:
    /// 1) Shelves with an exact/matching saved layout or already visible on connected screens.
    /// 2) Shelves whose display disappeared, neatly auto-parked onto the active display avoiding overlap.
    static func reconcile(
        shelves: [ShelfModel],
        for config: DisplayConfiguration
    ) -> [ResolvedShelfLayout] {
        guard !config.displays.isEmpty else {
            return shelves.map {
                ResolvedShelfLayout(
                    shelfId: $0.id,
                    frame: $0.frame.nsRect,
                    expandedHeight: $0.expandedHeight,
                    wasAutoParked: false,
                    matchedSavedPlacement: false
                )
            }
        }

        let activeDisplayKeys = Set(config.displays.map(\.key))
        var resolvedById: [UUID: ResolvedShelfLayout] = [:]
        var needsParking: [ShelfModel] = []
        var occupiedFrames: [NSRect] = []

        // Pass 1: Resolve shelves with exact config matches, partial display matches, or already-visible frames.
        for shelf in shelves {
            if let exactPlacement = shelf.displayLayouts[config.key] {
                if let targetDisplay = config.display(forKey: exactPlacement.displayKey) {
                    let materialized = materializeFrame(
                        from: exactPlacement,
                        isCollapsed: shelf.isCollapsed,
                        on: targetDisplay
                    )
                    let result = ResolvedShelfLayout(
                        shelfId: shelf.id,
                        frame: materialized.frame,
                        expandedHeight: materialized.expandedHeight,
                        wasAutoParked: false,
                        matchedSavedPlacement: true
                    )
                    resolvedById[shelf.id] = result
                    occupiedFrames.append(materialized.frame)
                    continue
                } else if let fallbackDisplay = config.bestDisplay(for: exactPlacement.frame.nsRect) {
                    let clamped = clampFrame(
                        exactPlacement.frame.nsRect,
                        isCollapsed: shelf.isCollapsed,
                        expandedHeight: exactPlacement.expandedHeight,
                        to: fallbackDisplay.visibleFrame
                    )
                    let result = ResolvedShelfLayout(
                        shelfId: shelf.id,
                        frame: clamped,
                        expandedHeight: max(minExpandedHeight, exactPlacement.expandedHeight),
                        wasAutoParked: false,
                        matchedSavedPlacement: true
                    )
                    resolvedById[shelf.id] = result
                    occupiedFrames.append(clamped)
                    continue
                }
            }

            if let partialMatch = bestPartialSavedPlacement(
                for: shelf,
                in: config,
                activeDisplayKeys: activeDisplayKeys
            ) {
                let materialized = materializeFrame(
                    from: partialMatch.placement,
                    isCollapsed: shelf.isCollapsed,
                    on: partialMatch.display
                )
                let result = ResolvedShelfLayout(
                    shelfId: shelf.id,
                    frame: materialized.frame,
                    expandedHeight: materialized.expandedHeight,
                    wasAutoParked: false,
                    matchedSavedPlacement: true
                )
                resolvedById[shelf.id] = result
                occupiedFrames.append(materialized.frame)
                continue
            }

            let currentRect = shelf.frame.nsRect
            if config.isRectSignificantlyVisible(currentRect),
               let display = config.bestDisplay(for: currentRect) {
                let clamped = clampFrame(
                    currentRect,
                    isCollapsed: shelf.isCollapsed,
                    expandedHeight: shelf.expandedHeight,
                    to: display.visibleFrame
                )
                let result = ResolvedShelfLayout(
                    shelfId: shelf.id,
                    frame: clamped,
                    expandedHeight: shelf.expandedHeight,
                    wasAutoParked: false,
                    matchedSavedPlacement: false
                )
                resolvedById[shelf.id] = result
                occupiedFrames.append(clamped)
                continue
            }

            needsParking.append(shelf)
        }

        // Pass 2: Temporarily park shelves from detached displays onto the primary/active display.
        if let targetDisplay = config.primaryDisplay ?? config.displays.first {
            for shelf in needsParking {
                let parkedFrame = computeParkedFrame(
                    for: shelf,
                    on: targetDisplay,
                    occupiedFrames: occupiedFrames
                )
                let result = ResolvedShelfLayout(
                    shelfId: shelf.id,
                    frame: parkedFrame,
                    expandedHeight: shelf.expandedHeight,
                    wasAutoParked: true,
                    matchedSavedPlacement: false
                )
                resolvedById[shelf.id] = result
                occupiedFrames.append(parkedFrame)
            }
        }

        return shelves.compactMap { resolvedById[$0.id] }
    }

    /// Computes a clean visible frame on the target display for a shelf moved manually via "メイン画面に移動".
    static func frameOnDisplay(
        for shelf: ShelfModel,
        display: DisplayDescriptor,
        occupiedFrames: [NSRect]
    ) -> NSRect {
        let vis = display.visibleFrame
        let size = fittedSize(
            for: shelf.frame.nsRect.size,
            isCollapsed: shelf.isCollapsed,
            expandedHeight: shelf.expandedHeight,
            in: vis
        )
        let centeredOrigin = NSPoint(
            x: vis.midX - size.width / 2,
            y: vis.midY - size.height / 2
        )
        let baseRect = clampOrigin(NSRect(origin: centeredOrigin, size: size), to: vis)
        return avoidOverlap(for: baseRect, in: vis, occupiedFrames: occupiedFrames)
    }

    // MARK: - Private Helpers

    private static func bestPartialSavedPlacement(
        for shelf: ShelfModel,
        in config: DisplayConfiguration,
        activeDisplayKeys: Set<String>
    ) -> (placement: ShelfDisplayPlacement, display: DisplayDescriptor)? {
        var bestCandidate: (
            placement: ShelfDisplayPlacement,
            display: DisplayDescriptor,
            overlapCount: Int,
            isExternal: Bool,
            configDisplayCount: Int
        )?

        for (savedConfigKey, placement) in shelf.displayLayouts {
            guard activeDisplayKeys.contains(placement.displayKey),
                  let display = config.display(forKey: placement.displayKey) else {
                continue
            }

            let savedKeys = Set(savedConfigKey.split(separator: "|").map(String.init))
            let overlapCount = savedKeys.intersection(activeDisplayKeys).count
            let isExternal = !display.isBuiltin
            let configDisplayCount = savedKeys.count

            let isBetter: Bool
            if let current = bestCandidate {
                if overlapCount != current.overlapCount {
                    isBetter = overlapCount > current.overlapCount
                } else if isExternal != current.isExternal {
                    isBetter = isExternal
                } else if configDisplayCount != current.configDisplayCount {
                    isBetter = configDisplayCount > current.configDisplayCount
                } else {
                    isBetter = false
                }
            } else {
                isBetter = true
            }

            if isBetter {
                bestCandidate = (placement, display, overlapCount, isExternal, configDisplayCount)
            }
        }

        guard let bestCandidate else { return nil }
        return (bestCandidate.placement, bestCandidate.display)
    }

    private static func computeParkedFrame(
        for shelf: ShelfModel,
        on targetDisplay: DisplayDescriptor,
        occupiedFrames: [NSRect]
    ) -> NSRect {
        let vis = targetDisplay.visibleFrame
        let insetVis = vis.width > parkMargin * 2 + CGFloat(minWidth) && vis.height > parkMargin * 2 + CGFloat(collapsedBarHeight)
            ? vis.insetBy(dx: parkMargin, dy: parkMargin)
            : vis

        let currentRect = shelf.frame.nsRect
        let size = fittedSize(
            for: currentRect.size,
            isCollapsed: shelf.isCollapsed,
            expandedHeight: shelf.expandedHeight,
            in: vis
        )

        // Start by clamping the shelf's original coordinates into the active display so
        // shelves coming from a right-hand sub-display park near the right side, left-hand near the left, etc.
        let initialOrigin = NSPoint(
            x: min(max(currentRect.minX, insetVis.minX), max(insetVis.minX, insetVis.maxX - size.width)),
            y: min(max(currentRect.minY, insetVis.minY), max(insetVis.minY, insetVis.maxY - size.height))
        )
        let baseRect = clampOrigin(NSRect(origin: initialOrigin, size: size), to: vis)
        return avoidOverlap(for: baseRect, in: vis, occupiedFrames: occupiedFrames)
    }

    private static func avoidOverlap(
        for baseRect: NSRect,
        in vis: NSRect,
        occupiedFrames: [NSRect]
    ) -> NSRect {
        func hasCloseOriginOverlap(_ rect: NSRect) -> Bool {
            occupiedFrames.contains { existing in
                abs(existing.minX - rect.minX) < 22 && abs(existing.maxY - rect.maxY) < 22
            }
        }

        if !hasCloseOriginOverlap(baseRect) {
            return baseRect
        }

        // Try cascading gently inward so headers never stack directly on top of each other.
        let maxAttempts = 24
        for step in 1...maxAttempts {
            let offset = CGFloat(step) * cascadeStep
            let candidates: [NSPoint] = [
                NSPoint(x: baseRect.minX - offset, y: baseRect.minY - offset),
                NSPoint(x: baseRect.minX + offset, y: baseRect.minY - offset),
                NSPoint(x: baseRect.minX - offset, y: baseRect.minY + offset),
                NSPoint(x: baseRect.minX + offset, y: baseRect.minY + offset),
                NSPoint(x: baseRect.minX, y: baseRect.minY - offset),
                NSPoint(x: baseRect.minX - offset, y: baseRect.minY)
            ]

            for origin in candidates {
                let candidate = clampOrigin(NSRect(origin: origin, size: baseRect.size), to: vis)
                if !hasCloseOriginOverlap(candidate) {
                    return candidate
                }
            }
        }

        return baseRect
    }

    private static func fittedSize(
        for currentSize: NSSize,
        isCollapsed: Bool,
        expandedHeight: Double,
        in vis: NSRect
    ) -> NSSize {
        let width = min(max(CGFloat(minWidth), currentSize.width), max(CGFloat(minWidth), vis.width))
        let desiredHeight: CGFloat = isCollapsed
            ? CGFloat(collapsedBarHeight)
            : max(CGFloat(minExpandedHeight), currentSize.height > CGFloat(collapsedBarHeight) ? currentSize.height : CGFloat(expandedHeight))
        let height = min(desiredHeight, max(CGFloat(collapsedBarHeight), vis.height))
        return NSSize(width: width, height: height)
    }

    private static func clampFrame(
        _ rect: NSRect,
        isCollapsed: Bool,
        expandedHeight: Double,
        to vis: NSRect
    ) -> NSRect {
        let size = fittedSize(for: rect.size, isCollapsed: isCollapsed, expandedHeight: expandedHeight, in: vis)
        let topEdge = rect.maxY
        let candidate = NSRect(x: rect.minX, y: topEdge - size.height, width: size.width, height: size.height)
        return clampOrigin(candidate, to: vis)
    }

    private static func clampOrigin(_ rect: NSRect, to vis: NSRect) -> NSRect {
        let maxX = max(vis.minX, vis.maxX - rect.width)
        let maxY = max(vis.minY, vis.maxY - rect.height)
        let x = min(max(rect.minX, vis.minX), maxX)
        let y = min(max(rect.minY, vis.minY), maxY)
        return NSRect(x: x, y: y, width: rect.width, height: rect.height)
    }
}
