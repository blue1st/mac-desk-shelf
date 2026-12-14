import Foundation
import AppKit

struct ShelfItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var path: String
    var customLabel: String?
    /// Original path under ~/Desktop when this item has been evacuated into the hidden vault.
    var originalDesktopPath: String?

    var isEvacuatedDesktopItem: Bool {
        originalDesktopPath != nil
    }

    var url: URL {
        URL(fileURLWithPath: path)
    }

    var displayName: String {
        if let customLabel, !customLabel.isEmpty {
            return customLabel
        }
        return FileManager.default.displayName(atPath: path)
    }

    var exists: Bool {
        DesktopVaultManager.shared.itemExistsOnDisk(atPath: path)
    }
}

enum ShelfThemeColor: String, Codable, CaseIterable, Identifiable {
    case charcoal = "charcoal"
    case midnight = "midnight"
    case ocean = "ocean"
    case forest = "forest"
    case wine = "wine"
    case frost = "frost"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .charcoal: return "ダークグレー"
        case .midnight: return "ミッドナイト"
        case .ocean: return "オーシャンブルー"
        case .forest: return "フォレストグリーン"
        case .wine: return "ワインレッド"
        case .frost: return "フロストホワイト"
        }
    }

    var nsColor: NSColor {
        switch self {
        case .charcoal:
            return NSColor(srgbRed: 0.12, green: 0.13, blue: 0.15, alpha: 1.0)
        case .midnight:
            return NSColor(srgbRed: 0.08, green: 0.11, blue: 0.22, alpha: 1.0)
        case .ocean:
            return NSColor(srgbRed: 0.07, green: 0.22, blue: 0.32, alpha: 1.0)
        case .forest:
            return NSColor(srgbRed: 0.09, green: 0.23, blue: 0.16, alpha: 1.0)
        case .wine:
            return NSColor(srgbRed: 0.26, green: 0.09, blue: 0.15, alpha: 1.0)
        case .frost:
            return NSColor(srgbRed: 0.88, green: 0.90, blue: 0.94, alpha: 1.0)
        }
    }

    var isLight: Bool {
        self == .frost
    }
}

struct CodableRect: Codable, Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    var nsRect: NSRect {
        NSRect(x: x, y: y, width: width, height: height)
    }

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    init(_ rect: NSRect) {
        self.x = rect.origin.x
        self.y = rect.origin.y
        self.width = rect.size.width
        self.height = rect.size.height
    }
}

struct ShelfDisplayPlacement: Codable, Equatable {
    /// Global AppKit screen coordinates at the time of saving.
    var frame: CodableRect
    /// Expanded height at the time of saving (used to keep top-edge & size intact when collapsed).
    var expandedHeight: Double
    /// Stable identifier of the display this shelf belonged to.
    var displayKey: String
    /// Horizontal offset from the display's visibleFrame.minX.
    var relativeX: Double
    /// Vertical offset downward from the display's visibleFrame.maxY to the shelf's top edge (frame.maxY).
    var relativeTopOffset: Double
    /// Display visibleFrame size at save time.
    var displayVisibleWidth: Double
    var displayVisibleHeight: Double
}

struct ShelfModel: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title: String
    var frame: CodableRect
    var isLocked: Bool = false
    var isCollapsed: Bool = false
    var expandedHeight: Double = 280
    var opacity: Double = 0.65
    var themeColor: ShelfThemeColor = .charcoal
    var iconSize: Double = 48
    var items: [ShelfItem] = []
    /// Saved placements keyed by display configuration signature.
    var displayLayouts: [String: ShelfDisplayPlacement] = [:]
    /// The display configuration signature active when `frame` was last explicitly saved.
    var lastDisplayConfigKey: String? = nil

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case frame
        case isLocked
        case isCollapsed
        case expandedHeight
        case opacity
        case themeColor
        case iconSize
        case items
        case displayLayouts
        case lastDisplayConfigKey
    }

    init(
        id: UUID = UUID(),
        title: String,
        frame: CodableRect,
        isLocked: Bool = false,
        isCollapsed: Bool = false,
        expandedHeight: Double = 280,
        opacity: Double = 0.65,
        themeColor: ShelfThemeColor = .charcoal,
        iconSize: Double = 48,
        items: [ShelfItem] = [],
        displayLayouts: [String: ShelfDisplayPlacement] = [:],
        lastDisplayConfigKey: String? = nil
    ) {
        self.id = id
        self.title = title
        self.frame = frame
        self.isLocked = isLocked
        self.isCollapsed = isCollapsed
        self.expandedHeight = expandedHeight
        self.opacity = opacity
        self.themeColor = themeColor
        self.iconSize = iconSize
        self.items = items
        self.displayLayouts = displayLayouts
        self.lastDisplayConfigKey = lastDisplayConfigKey
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.title = try container.decode(String.self, forKey: .title)
        self.frame = try container.decode(CodableRect.self, forKey: .frame)
        self.isLocked = try container.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        self.isCollapsed = try container.decodeIfPresent(Bool.self, forKey: .isCollapsed) ?? false
        self.expandedHeight = try container.decodeIfPresent(Double.self, forKey: .expandedHeight) ?? 280
        self.opacity = try container.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.65
        self.themeColor = try container.decodeIfPresent(ShelfThemeColor.self, forKey: .themeColor) ?? .charcoal
        self.iconSize = try container.decodeIfPresent(Double.self, forKey: .iconSize) ?? 48
        self.items = try container.decodeIfPresent([ShelfItem].self, forKey: .items) ?? []
        self.displayLayouts = try container.decodeIfPresent([String: ShelfDisplayPlacement].self, forKey: .displayLayouts) ?? [:]
        self.lastDisplayConfigKey = try container.decodeIfPresent(String.self, forKey: .lastDisplayConfigKey)
    }
}
