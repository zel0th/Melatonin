import XCTest
@testable import MelatoninCore

final class MenuPanelGeometryTests: XCTestCase {
    func testExpandedSectionsKeepSameTop() {
        let top = 896.0
        let heights = [310.0, 416.0, 492.0]
        let origins = heights.map { MenuPanelGeometry.anchoredOriginY(top:top,frameHeight:$0) }
        XCTAssertEqual(origins, [586,480,404])
        for (origin,height) in zip(origins,heights) { XCTAssertEqual(origin + height, top) }
    }
    func testExpandedAndCollapsedFramesRestoreOriginalTopAndBottom() {
        let top=729.0
        let cycle=[441.0,527.0,580.0,527.0,441.0]
        for _ in 0..<10 {
            let origins=cycle.map{MenuPanelGeometry.anchoredOriginY(top:top,frameHeight:$0)}
            XCTAssertEqual(origins.first,origins.last)
            for (origin,height) in zip(origins,cycle){XCTAssertEqual(origin+height,top)}
        }
    }
    func testRetained613PointNativeFrameUsesMeasuredContentInstead() {
        let collapsed=MenuPanelGeometry.panelContentHeight(viewportHeight:413,headerHeight:26)
        XCTAssertEqual(collapsed,474)
        let frame=MenuPanelGeometry.frameHeight(desiredContentHeight:collapsed,maximumContentHeight:800,chromeHeight:0)
        XCTAssertEqual(frame,474)
        XCTAssertNotEqual(frame,613)
        XCTAssertEqual(MenuPanelGeometry.anchoredOriginY(top:850,frameHeight:frame),376)
        let expanded=MenuPanelGeometry.frameHeight(desiredContentHeight:613,maximumContentHeight:800,chromeHeight:0)
        XCTAssertEqual(expanded,613)
        XCTAssertEqual(MenuPanelGeometry.frameHeight(desiredContentHeight:collapsed,maximumContentHeight:800,chromeHeight:0),frame)
    }
    func testRequestedFrameRespectsAvailableContentAndChrome() {
        let actual=MenuPanelGeometry.frameHeight(desiredContentHeight:800,maximumContentHeight:391,chromeHeight:14)
        XCTAssertEqual(actual,405)
        XCTAssertEqual(MenuPanelGeometry.anchoredOriginY(top:440,frameHeight:actual),35)
    }
    func testSmallDisplayLimitsOnlyScrollableViewport() {
        let available = MenuPanelGeometry.contentHeight(top:440,screenBottom:30,chromeHeight:14)
        XCTAssertEqual(available,391)
        let collapsed = MenuPanelGeometry.viewportHeight(naturalHeight:200,maximumContentHeight:available,headerHeight:26)
        let expanded = MenuPanelGeometry.viewportHeight(naturalHeight:600,maximumContentHeight:available,headerHeight:26)
        XCTAssertEqual(collapsed,200)
        XCTAssertEqual(expanded,330)
        XCTAssertLessThanOrEqual(expanded + 26 + 35,available)
    }
    func testNegativeOriginSecondaryDisplay() {
        XCTAssertEqual(MenuPanelGeometry.contentHeight(top:-100,screenBottom:-800,chromeHeight:20),675)
        XCTAssertEqual(MenuPanelGeometry.anchoredOriginY(top:-100,frameHeight:250),-350)
    }
    func testVeryLimitedDisplayNeverProducesInvalidFrame() {
        XCTAssertEqual(MenuPanelGeometry.viewportHeight(naturalHeight:300,maximumContentHeight:20,headerHeight:30),1)
    }
}
