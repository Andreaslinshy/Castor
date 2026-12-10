import AppKit
import CoreGraphics
import Foundation

public enum WindowOcclusionHelper {
    /// Converts an AppKit bottom-left screen frame to Quartz top-left coordinates.
    public static func toQuartzRect(_ appKitFrame: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: appKitFrame.origin.x,
            y: primaryScreenHeight - appKitFrame.maxY,
            width: appKitFrame.width,
            height: appKitFrame.height
        )
    }

    /// Returns true if any window in `aboveQuartzRects` (or their summed capped overlap)
    /// covers at least `threshold` (default 15%) of `mainAppKitFrame`.
    public static func isOccluded(
        mainAppKitFrame: CGRect,
        aboveQuartzRects: [CGRect],
        primaryScreenHeight: CGFloat,
        threshold: CGFloat = 0.15
    ) -> Bool {
        let mainArea = mainAppKitFrame.width * mainAppKitFrame.height
        guard mainArea > 0, !aboveQuartzRects.isEmpty else { return false }

        let mainQuartz = toQuartzRect(mainAppKitFrame, primaryScreenHeight: primaryScreenHeight)
        var totalCovered: CGFloat = 0

        for rect in aboveQuartzRects {
            let intersection = mainQuartz.intersection(rect)
            guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else {
                continue
            }
            let ratio = (intersection.width * intersection.height) / mainArea
            if ratio >= threshold {
                return true
            }
            totalCovered += intersection.width * intersection.height
            if (totalCovered / mainArea) >= threshold {
                return true
            }
        }

        return false
    }

    /// Queries the macOS WindowServer for on-screen windows stacked above `window`
    /// belonging to other processes (requires zero sensitive permissions).
    @MainActor
    public static func isWindowOccluded(_ window: NSWindow, threshold: CGFloat = 0.15) -> Bool {
        guard window.isVisible, window.windowNumber > 0 else { return false }
        guard let primaryScreenHeight = NSScreen.screens.first?.frame.height else { return false }

        let windowID = CGWindowID(window.windowNumber)
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenAboveWindow, .excludeDesktopElements],
            windowID
        ) as? [[String: Any]] else {
            return false
        }

        let currentPID = ProcessInfo.processInfo.processIdentifier
        var aboveRects: [CGRect] = []

        for info in infoList {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID != currentPID,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let alpha = info[kCGWindowAlpha as String] as? Double,
                  alpha > 0.01,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }
            // Ignore tiny invisible helper windows (e.g., 1x1 tracking windows)
            if bounds.width >= 24 && bounds.height >= 24 {
                aboveRects.append(bounds)
            }
        }

        return isOccluded(
            mainAppKitFrame: window.frame,
            aboveQuartzRects: aboveRects,
            primaryScreenHeight: primaryScreenHeight,
            threshold: threshold
        )
    }
}
