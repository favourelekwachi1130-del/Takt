import CoreGraphics
import Foundation

/// Size-driven layout for resizable windows, including iPhone Duo’s outer and inner displays.
/// Decisions use the view’s width and height. They do not use device idiom or orientation.
enum TaktWindowLayout {
    enum VerticalBarEdge: Equatable {
        case leading
        case trailing
    }

    struct Insets: Equatable {
        var top: CGFloat
        var leading: CGFloat
        var bottom: CGFloat
        var trailing: CGFloat

        static let zero = Insets(top: 0, leading: 0, bottom: 0, trailing: 0)
    }

    /// Inner Duo, open and upright, is about 951×669 pt. A talk uses two columns when the window is wider than it is tall.
    static func usesTalkColumns(width: CGFloat, height: CGFloat) -> Bool {
        width >= 640 && width > height
    }

    /// A laptop fold is the horizontal hinge. Book pose keeps a vertical hinge and stays one layout.
    static func usesLaptopSplit(_ divisions: [CGRect]) -> Bool {
        guard let fold = divisions.first else { return false }
        return !foldIsVertical(fold)
    }

    /// A flat wide window keeps the side-by-side talk. A laptop fold stacks the ring above the hinge and the controls below it.
    /// Book pose keeps one talk layout, even though that window is also wide.
    static func usesTalkPanes(width: CGFloat, height: CGFloat, divisions: [CGRect] = []) -> Bool {
        if usesLaptopSplit(divisions) { return true }
        if let fold = divisions.first, foldIsVertical(fold) { return false }
        return usesTalkColumns(width: width, height: height)
    }

    /// Keep the live ring readable on the outer display and in a short landscape window.
    /// The floor stays low enough that an Island-sized open transition can shrink the ring
    /// instead of forcing a 132 pt circle into a window that is still smaller than that.
    static func ringDiameter(preferred: CGFloat, availableWidth: CGFloat, availableHeight: CGFloat) -> CGFloat {
        let widthCap = max(64, availableWidth - 48)
        let heightCap = max(64, availableHeight * 0.46)
        return min(preferred, widthCap, heightCap)
    }

    /// Gantt labels shrink on a compact outer display and grow a little on the inner display.
    static func ganttLabelWidth(totalWidth: CGFloat) -> CGFloat {
        min(148, max(72, totalWidth * 0.30))
    }

    /// Bottom tab bars add height. Vertical Duo bars add a side inset and leave the bottom clear.
    static func miniBarChrome(
        safe: Insets,
        verticalBar: VerticalBarEdge?,
        tabBarHeight: CGFloat = 49,
        verticalBarWidth: CGFloat = 72
    ) -> Insets {
        var chrome = safe
        if let verticalBar {
            switch verticalBar {
            case .leading:
                chrome.leading = max(chrome.leading, verticalBarWidth)
            case .trailing:
                chrome.trailing = max(chrome.trailing, verticalBarWidth)
            }
        } else {
            chrome.bottom += tabBarHeight
        }
        return chrome
    }

    /// A vertical fold splits the display into left and right pages. A horizontal fold splits it into top and bottom.
    static func foldIsVertical(_ division: CGRect) -> Bool {
        division.height >= division.width
    }

    /// Move a floating control off a fold or camera without jumping it across the window.
    static func frameAvoidingReservedRegions(
        _ frame: CGRect,
        divisions: [CGRect],
        occlusions: [CGRect],
        in bounds: CGRect,
        margin: CGFloat = 8
    ) -> CGRect {
        var placed = frame
        for region in divisions + occlusions where placed.intersects(region.insetBy(dx: -margin, dy: -margin)) {
            placed = nudged(placed, awayFrom: region, in: bounds, margin: margin)
        }
        return placed.intersection(bounds).isNull ? frame : placed
    }

    private static func nudged(_ frame: CGRect, awayFrom region: CGRect, in bounds: CGRect, margin: CGFloat) -> CGRect {
        let verticalFold = region.height >= region.width
        if verticalFold {
            let leftSpace = region.minX - bounds.minX
            let rightSpace = bounds.maxX - region.maxX
            let preferLeft = frame.midX <= region.midX || rightSpace < frame.width + margin
            if preferLeft, leftSpace >= frame.width + margin {
                return CGRect(
                    x: min(frame.minX, region.minX - margin - frame.width),
                    y: frame.minY,
                    width: frame.width,
                    height: frame.height
                )
            }
            if rightSpace >= frame.width + margin {
                return CGRect(
                    x: max(frame.minX, region.maxX + margin),
                    y: frame.minY,
                    width: frame.width,
                    height: frame.height
                )
            }
        } else {
            let topSpace = region.minY - bounds.minY
            let bottomSpace = bounds.maxY - region.maxY
            let preferTop = frame.midY <= region.midY || bottomSpace < frame.height + margin
            if preferTop, topSpace >= frame.height + margin {
                return CGRect(
                    x: frame.minX,
                    y: min(frame.minY, region.minY - margin - frame.height),
                    width: frame.width,
                    height: frame.height
                )
            }
            if bottomSpace >= frame.height + margin {
                return CGRect(
                    x: frame.minX,
                    y: max(frame.minY, region.maxY + margin),
                    width: frame.width,
                    height: frame.height
                )
            }
        }
        return frame
    }
}
