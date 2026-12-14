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
}
