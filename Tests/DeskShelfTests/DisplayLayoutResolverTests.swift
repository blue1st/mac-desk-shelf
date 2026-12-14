import XCTest
import AppKit
@testable import DeskShelf

final class DisplayLayoutResolverTests: XCTestCase {

    // MARK: - Fixtures

    private let builtinDisplay = DisplayDescriptor(
        key: "builtin-1552-41054",
        name: "Built-in Retina Display",
        frame: NSRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: NSRect(x: 0, y: 70, width: 1512, height: 874),
        isBuiltin: true,
        isPrimary: true
    )

    private let subDisplayRight = DisplayDescriptor(
        key: "ext-4268-41234-987654",
        name: "DELL U2723QE",
        frame: NSRect(x: 1512, y: 0, width: 2560, height: 1440),
        visibleFrame: NSRect(x: 1512, y: 0, width: 2560, height: 1415),
        isBuiltin: false,
        isPrimary: false
    )

    private let subDisplayLeft = DisplayDescriptor(
        key: "ext-4268-41234-987654",
        name: "DELL U2723QE",
        frame: NSRect(x: -2560, y: 0, width: 2560, height: 1440),
        visibleFrame: NSRect(x: -2560, y: 0, width: 2560, height: 1415),
        isBuiltin: false,
        isPrimary: false
    )

    private let thirdDisplay = DisplayDescriptor(
        key: "virtual-iPad",
        name: "iPad",
        frame: NSRect(x: 4072, y: 0, width: 1194, height: 834),
        visibleFrame: NSRect(x: 4072, y: 0, width: 1194, height: 809),
        isBuiltin: false,
        isPrimary: false
    )

    private var singleConfig: DisplayConfiguration {
        DisplayConfiguration(displays: [builtinDisplay])
    }

    private var dualRightConfig: DisplayConfiguration {
        DisplayConfiguration(displays: [builtinDisplay, subDisplayRight])
    }

    private var dualLeftConfig: DisplayConfiguration {
        DisplayConfiguration(displays: [builtinDisplay, subDisplayLeft])
    }

    private var tripleConfig: DisplayConfiguration {
        DisplayConfiguration(displays: [builtinDisplay, subDisplayRight, thirdDisplay])
    }

    // MARK: - Tests

    func testUnplugAndReplugSubDisplayRestoresExactPosition() {
        let builtinShelfFrame = NSRect(x: 1100, y: 600, width: 340, height: 270)
        let subShelfFrame = NSRect(x: 3600, y: 980, width: 360, height: 320)

        var builtinShelf = ShelfModel(
            title: "Main Shelf",
            frame: CodableRect(builtinShelfFrame),
            expandedHeight: 270
        )
        builtinShelf.displayLayouts[dualRightConfig.key] = DisplayLayoutResolver.makePlacement(
            frame: builtinShelfFrame,
            expandedHeight: 270,
            in: dualRightConfig
        )

        var subShelf = ShelfModel(
            title: "Sub Shelf",
            frame: CodableRect(subShelfFrame),
            expandedHeight: 320
        )
        subShelf.displayLayouts[dualRightConfig.key] = DisplayLayoutResolver.makePlacement(
            frame: subShelfFrame,
            expandedHeight: 320,
            in: dualRightConfig
        )

        // 1. Unplug sub-display -> single display config
        let detachedResults = DisplayLayoutResolver.reconcile(
            shelves: [builtinShelf, subShelf],
            for: singleConfig
        )
        XCTAssertEqual(detachedResults.count, 2)

        let detachedMain = detachedResults[0]
        let detachedSub = detachedResults[1]

        // Main shelf stays untouched on built-in display
        XCTAssertFalse(detachedMain.wasAutoParked)
        assertRectEqual(detachedMain.frame, builtinShelfFrame)

        // Sub shelf is temporarily parked neatly inside built-in visibleFrame
        XCTAssertTrue(detachedSub.wasAutoParked)
        XCTAssertTrue(builtinDisplay.visibleFrame.contains(detachedSub.frame))

        // Apply detached frames to models (without saving auto-parked position into singleConfig)
        builtinShelf.frame = CodableRect(detachedMain.frame)
        subShelf.frame = CodableRect(detachedSub.frame)

        // 2. Replug sub-display -> dual config
        let restoredResults = DisplayLayoutResolver.reconcile(
            shelves: [builtinShelf, subShelf],
            for: dualRightConfig
        )
        XCTAssertEqual(restoredResults.count, 2)

        XCTAssertFalse(restoredResults[0].wasAutoParked)
        XCTAssertTrue(restoredResults[0].matchedSavedPlacement)
        assertRectEqual(restoredResults[0].frame, builtinShelfFrame)

        XCTAssertFalse(restoredResults[1].wasAutoParked)
        XCTAssertTrue(restoredResults[1].matchedSavedPlacement)
        assertRectEqual(restoredResults[1].frame, subShelfFrame)
    }

    func testCustomSingleDisplayPositionIsRememberedSeparatelyFromDualConfig() {
        let dualFrame = NSRect(x: 2000, y: 800, width: 340, height: 280)
        let customSingleFrame = NSRect(x: 40, y: 120, width: 300, height: 240)

        var shelf = ShelfModel(
            title: "Work",
            frame: CodableRect(dualFrame),
            expandedHeight: 280
        )
        shelf.displayLayouts[dualRightConfig.key] = DisplayLayoutResolver.makePlacement(
            frame: dualFrame,
            expandedHeight: 280,
            in: dualRightConfig
        )

        // Unplug -> user moves shelf to customSingleFrame on built-in display
        shelf.frame = CodableRect(customSingleFrame)
        shelf.expandedHeight = 240
        shelf.displayLayouts[singleConfig.key] = DisplayLayoutResolver.makePlacement(
            frame: customSingleFrame,
            expandedHeight: 240,
            in: singleConfig
        )

        // Replug sub-display -> restores dualFrame
        let restoredDual = DisplayLayoutResolver.reconcile(shelves: [shelf], for: dualRightConfig)
        assertRectEqual(restoredDual[0].frame, dualFrame)
        XCTAssertEqual(restoredDual[0].expandedHeight, 280, accuracy: 0.5)

        shelf.frame = CodableRect(restoredDual[0].frame)
        shelf.expandedHeight = restoredDual[0].expandedHeight

        // Unplug again -> restores customSingleFrame instead of auto-parking
        let restoredSingle = DisplayLayoutResolver.reconcile(shelves: [shelf], for: singleConfig)
        XCTAssertFalse(restoredSingle[0].wasAutoParked)
        XCTAssertTrue(restoredSingle[0].matchedSavedPlacement)
        assertRectEqual(restoredSingle[0].frame, customSingleFrame)
        XCTAssertEqual(restoredSingle[0].expandedHeight, 240, accuracy: 0.5)
    }

    func testSubDisplayMovedFromRightToLeftRestoresRelativePositionOnSubDisplay() {
        // Placed 200pt from left and 100pt down from top of subDisplayRight
        let originalFrame = NSRect(x: 1512 + 200, y: 1415 - 100 - 260, width: 320, height: 260)
        var shelf = ShelfModel(title: "Side", frame: CodableRect(originalFrame), expandedHeight: 260)
        shelf.displayLayouts[dualRightConfig.key] = DisplayLayoutResolver.makePlacement(
            frame: originalFrame,
            expandedHeight: 260,
            in: dualRightConfig
        )

        // Same monitor reconnects arranged on the LEFT side of built-in display
        XCTAssertEqual(dualRightConfig.key, dualLeftConfig.key)
        let restored = DisplayLayoutResolver.reconcile(shelves: [shelf], for: dualLeftConfig)
        XCTAssertFalse(restored[0].wasAutoParked)

        let expectedOnLeft = NSRect(x: -2560 + 200, y: 1415 - 100 - 260, width: 320, height: 260)
        assertRectEqual(restored[0].frame, expectedOnLeft)
    }

    func testCollapsedShelfPreservesTopEdgeAndExpandedHeightOnRestore() {
        let expandedFrame = NSRect(x: 2200, y: 900, width: 340, height: 300) // top edge = 1200
        var shelf = ShelfModel(
            title: "Docs",
            frame: CodableRect(expandedFrame),
            isCollapsed: false,
            expandedHeight: 300
        )
        shelf.displayLayouts[dualRightConfig.key] = DisplayLayoutResolver.makePlacement(
            frame: expandedFrame,
            expandedHeight: 300,
            in: dualRightConfig
        )

        // While disconnected, user collapses the shelf
        shelf.isCollapsed = true
        shelf.frame = CodableRect(x: 100, y: 500, width: 340, height: 38)

        // Reconnect sub-display -> top edge should return to 1200, height stays 38, expandedHeight stays 300
        let restored = DisplayLayoutResolver.reconcile(shelves: [shelf], for: dualRightConfig)
        XCTAssertEqual(restored[0].frame.minX, 2200, accuracy: 0.5)
        XCTAssertEqual(restored[0].frame.maxY, 1200, accuracy: 0.5)
        XCTAssertEqual(restored[0].frame.height, 38, accuracy: 0.5)
        XCTAssertEqual(restored[0].expandedHeight, 300, accuracy: 0.5)
    }

    func testMultipleSubDisplayShelvesAvoidStackingWhenAutoParked() {
        let subFrame1 = NSRect(x: 3500, y: 900, width: 320, height: 240)
        let subFrame2 = NSRect(x: 3500, y: 600, width: 320, height: 240)
        let mainFrame = NSRect(x: 1172, y: 684, width: 320, height: 240)

        var mainShelf = ShelfModel(title: "Main", frame: CodableRect(mainFrame), expandedHeight: 240)
        mainShelf.displayLayouts[dualRightConfig.key] = DisplayLayoutResolver.makePlacement(
            frame: mainFrame, expandedHeight: 240, in: dualRightConfig
        )

        var sub1 = ShelfModel(title: "Sub 1", frame: CodableRect(subFrame1), expandedHeight: 240)
        sub1.displayLayouts[dualRightConfig.key] = DisplayLayoutResolver.makePlacement(
            frame: subFrame1, expandedHeight: 240, in: dualRightConfig
        )

        var sub2 = ShelfModel(title: "Sub 2", frame: CodableRect(subFrame2), expandedHeight: 240)
        sub2.displayLayouts[dualRightConfig.key] = DisplayLayoutResolver.makePlacement(
            frame: subFrame2, expandedHeight: 240, in: dualRightConfig
        )

        // Put sub shelves BEFORE mainShelf to verify two-pass collision avoidance
        let results = DisplayLayoutResolver.reconcile(
            shelves: [sub1, sub2, mainShelf],
            for: singleConfig
        )

        let parked1 = results[0].frame
        let parked2 = results[1].frame
        let resolvedMain = results[2].frame

        XCTAssertTrue(builtinDisplay.visibleFrame.contains(parked1))
        XCTAssertTrue(builtinDisplay.visibleFrame.contains(parked2))
        assertRectEqual(resolvedMain, mainFrame)

        // None of the three shelves should share identical header top-left corners
        XCTAssertFalse(abs(parked1.minX - resolvedMain.minX) < 20 && abs(parked1.maxY - resolvedMain.maxY) < 20)
        XCTAssertFalse(abs(parked2.minX - parked1.minX) < 20 && abs(parked2.maxY - parked1.maxY) < 20)
    }

    func testAddingThirdDisplayUsesPartialMatchToRestoreSubDisplayShelf() {
        let subFrame = NSRect(x: 2400, y: 800, width: 340, height: 280)
        let singleFrame = NSRect(x: 100, y: 400, width: 340, height: 280)

        var shelf = ShelfModel(title: "Sub Shelf", frame: CodableRect(singleFrame), expandedHeight: 280)
        shelf.displayLayouts[dualRightConfig.key] = DisplayLayoutResolver.makePlacement(
            frame: subFrame, expandedHeight: 280, in: dualRightConfig
        )
        shelf.displayLayouts[singleConfig.key] = DisplayLayoutResolver.makePlacement(
            frame: singleFrame, expandedHeight: 280, in: singleConfig
        )

        // Never seen tripleConfig before, but dualRightConfig overlaps 2 displays (builtin + sub)
        let resolved = DisplayLayoutResolver.reconcile(shelves: [shelf], for: tripleConfig)
        XCTAssertFalse(resolved[0].wasAutoParked)
        XCTAssertTrue(resolved[0].matchedSavedPlacement)
        assertRectEqual(resolved[0].frame, subFrame)
    }

    func testOversizedShelfClampsOnSmallScreenAndRestoresFullSizeOnSubDisplay() {
        let tallSubFrame = NSRect(x: 2000, y: 100, width: 400, height: 1100)
        var shelf = ShelfModel(title: "Tall", frame: CodableRect(tallSubFrame), expandedHeight: 1100)
        shelf.displayLayouts[dualRightConfig.key] = DisplayLayoutResolver.makePlacement(
            frame: tallSubFrame, expandedHeight: 1100, in: dualRightConfig
        )

        let parked = DisplayLayoutResolver.reconcile(shelves: [shelf], for: singleConfig)
        XCTAssertTrue(parked[0].wasAutoParked)
        XCTAssertLessThanOrEqual(parked[0].frame.height, builtinDisplay.visibleFrame.height)
        // Expanded height is preserved for later restoration
        XCTAssertEqual(parked[0].expandedHeight, 1100, accuracy: 0.5)

        shelf.frame = CodableRect(parked[0].frame)
        shelf.expandedHeight = parked[0].expandedHeight

        let restored = DisplayLayoutResolver.reconcile(shelves: [shelf], for: dualRightConfig)
        assertRectEqual(restored[0].frame, tallSubFrame)
    }

    func testLegacyV010ShelfJSONDecodesCleanly() throws {
        let legacyJSON = """
        [
          {
            "expandedHeight": 270,
            "frame": { "height": 270, "width": 340, "x": 1000, "y": 500 },
            "iconSize": 48,
            "id": "11111111-1111-1111-1111-111111111111",
            "isCollapsed": false,
            "isLocked": true,
            "items": [],
            "opacity": 0.68,
            "themeColor": "charcoal",
            "title": "既存シェルフ"
          }
        ]
        """
        let data = try XCTUnwrap(legacyJSON.data(using: .utf8))
        let decoded = try JSONDecoder().decode([ShelfModel].self, from: data)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].title, "既存シェルフ")
        XCTAssertTrue(decoded[0].isLocked)
        XCTAssertTrue(decoded[0].displayLayouts.isEmpty)
        XCTAssertNil(decoded[0].lastDisplayConfigKey)
    }

    // MARK: - Helpers

    private func assertRectEqual(_ lhs: NSRect, _ rhs: NSRect, accuracy: CGFloat = 0.5, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(lhs.origin.x, rhs.origin.x, accuracy: accuracy, "x mismatch", file: file, line: line)
        XCTAssertEqual(lhs.origin.y, rhs.origin.y, accuracy: accuracy, "y mismatch", file: file, line: line)
        XCTAssertEqual(lhs.size.width, rhs.size.width, accuracy: accuracy, "width mismatch", file: file, line: line)
        XCTAssertEqual(lhs.size.height, rhs.size.height, accuracy: accuracy, "height mismatch", file: file, line: line)
    }
}
