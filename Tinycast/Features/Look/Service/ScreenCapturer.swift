import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// One still of a display, in memory only, with every window of this app left out.
enum ScreenCapturer {
    enum Failure: Error { case noDisplay, encoding, tooLarge }

    /// Nil off every display: unlike `NSScreen.underCursor`, never falls back to `NSScreen.main`.
    @MainActor
    static func screenUnderPointer() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
    }

    @MainActor
    static func displayUnderPointer() -> CGDirectDisplayID? {
        screenUnderPointer()?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    static func capture(display displayID: CGDirectDisplayID) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw Failure.noDisplay
        }
        // By process and bundle ID: excludes the palette, HUDs, dialogs, and the Settings process.
        let ownBundleID = Bundle.main.bundleIdentifier
        let own = content.applications.filter {
            $0.processID == getpid() || (ownBundleID != nil && $0.bundleIdentifier == ownBundleID)
        }
        let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
        let size = LookCaptureSize.pixels(
            width: display.width, height: display.height, scale: Double(filter.pointPixelScale))
        let configuration = SCStreamConfiguration()
        configuration.width = size.width
        configuration.height = size.height
        configuration.showsCursor = false
        configuration.capturesAudio = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    /// The bytes the AI route sends as a data URL; never written to a file, cache or pasteboard.
    @concurrent
    static func encode(_ image: CGImage, budget: Int = AIAttachmentBudget.maxBytes) async throws -> AIImage {
        guard let fit = try LookImageEncoding.first(fitting: budget, encode: {
            try Task.checkCancellation()
            return try data(image, as: $0)
        })
        else { throw Failure.tooLarge }
        return AIImage(data: fit.data, mimeType: fit.encoding.mimeType)
    }

    private static func data(_ image: CGImage, as encoding: LookImageEncoding) throws -> Data {
        let data = NSMutableData()
        let (type, options): (UTType, [CFString: Any]) =
            switch encoding {
            case .png: (.png, [:])
            case .jpeg(let quality): (.jpeg, [kCGImageDestinationLossyCompressionQuality: quality])
            }
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)
        else { throw Failure.encoding }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure.encoding }
        return data as Data
    }
}
