import Foundation

/// Positive screen coordinates are in AppKit points; larger y is higher on macOS.
/// A status menu keeps the current upper edge and consumes free space below it.
public enum MenuPanelGeometry {
    public static func contentHeight(top: Double, screenBottom: Double, chromeHeight: Double, gap: Double = 5) -> Double {
        max(1, floor(top - screenBottom - max(0, chromeHeight) - max(0, gap)))
    }
    public static func viewportHeight(naturalHeight: Double, maximumContentHeight: Double, headerHeight: Double,
                                      paddingAndSpacing: Double = 35) -> Double {
        max(1, min(ceil(naturalHeight), floor(maximumContentHeight - headerHeight - paddingAndSpacing)))
    }
    public static func panelContentHeight(viewportHeight:Double,headerHeight:Double,paddingAndSpacing:Double=35)->Double {
        max(1,max(0,viewportHeight)+max(0,headerHeight)+max(0,paddingAndSpacing))
    }
    public static func frameHeight(desiredContentHeight:Double,maximumContentHeight:Double,chromeHeight:Double)->Double {
        max(1,min(max(1,desiredContentHeight),max(1,maximumContentHeight)))+max(0,chromeHeight)
    }
    public static func anchoredOriginY(top: Double, frameHeight: Double) -> Double {
        top - frameHeight
    }
}
