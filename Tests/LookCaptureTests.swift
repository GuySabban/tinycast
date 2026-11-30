import AppKit
import CoreGraphics
import ImageIO

/// The capture's encoding through the shipped ImageIO path; a live capture only when opted in.
@main
@MainActor
struct LookCaptureTests {
    static var failures = 0
    static var passes = 0

    static func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) {
        do {
            if try condition() {
                passes += 1
                return
            }
        } catch {
            print("  error: \(error)")
        }
        failures += 1
        print("FAIL: \(message)")
    }

    static func main() async {
        await flatScreenStaysPNG()
        await noisyScreenFallsToJPEG()
        await tinyBudgetFails()
        await cancelledEncodeStops()
        if ProcessInfo.processInfo.environment["TINYCAST_TEST_LOOK_CAPTURE"] == "1" {
            await liveCaptureLeavesOwnWindowsOut()
        } else {
            print("skipped the live capture: set TINYCAST_TEST_LOOK_CAPTURE=1 with Screen Recording granted")
        }

        print("\(passes) passed, \(failures) failed")
        if failures > 0 { exit(1) }
    }

    /// RGBA pixels from `fill`, so a case can draw anything from a flat page to pure noise.
    static func image(width: Int, height: Int, fill: (inout [UInt8]) -> Void) -> CGImage {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        fill(&pixels)
        let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }

    static func decoded(_ data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    static func flatScreenStaysPNG() async {
        let page = image(width: 3024, height: 1964) { _ in }
        do {
            let encoded = try await ScreenCapturer.encode(page)
            expect(encoded.mimeType == "image/png", "a plain page stays lossless: \(encoded.mimeType)")
            expect(encoded.data.count <= AIAttachmentBudget.maxBytes, "within the attachment budget")
            expect(encoded.dataURL.hasPrefix("data:image/png;base64,"), "sent as a PNG data URL")
            let back = decoded(encoded.data)
            expect(back?.width == 3024 && back?.height == 1964, "decodes at the capture's size")
        } catch {
            expect(false, "flat page encodes: \(error)")
        }
    }

    static func noisyScreenFallsToJPEG() async {
        var generator = SystemRandomNumberGenerator()
        let noise = image(width: 4096, height: 2304) { pixels in
            for index in pixels.indices where index % 4 != 3 { pixels[index] = .random(in: 0...255, using: &generator) }
        }
        do {
            let encoded = try await ScreenCapturer.encode(noise)
            expect(encoded.mimeType == "image/jpeg", "noise at the size cap leaves PNG: \(encoded.mimeType)")
            expect(encoded.data.count <= AIAttachmentBudget.maxBytes, "JPEG fits: \(encoded.data.count) bytes")
            let back = decoded(encoded.data)
            expect(back?.width == 4096 && back?.height == 2304, "JPEG keeps the pixel size")
            print("  noise 4096 x 2304: \(encoded.data.count) bytes as \(encoded.mimeType)")
        } catch {
            expect(false, "noise encodes within the budget: \(error)")
        }
    }

    static func tinyBudgetFails() async {
        let page = image(width: 64, height: 64) { _ in }
        do {
            _ = try await ScreenCapturer.encode(page, budget: 16)
            expect(false, "an image past every rung must fail")
        } catch ScreenCapturer.Failure.tooLarge {
            expect(true, "too large past the last rung")
        } catch {
            expect(false, "wrong failure: \(error)")
        }
    }

    static func cancelledEncodeStops() async {
        let page = image(width: 64, height: 64) { _ in }
        let task = Task { try await ScreenCapturer.encode(page, budget: 16) }
        task.cancel()
        do {
            _ = try await task.value
            expect(false, "a cancelled encode must not return")
        } catch is CancellationError {
            expect(true, "a cancelled encode throws CancellationError")
        } catch {
            expect(false, "cancelled encode ran on: \(error)")
        }
    }

    static func liveCaptureLeavesOwnWindowsOut() async {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        guard let screen = ScreenCapturer.screenUnderPointer(),
            let display = ScreenCapturer.displayUnderPointer()
        else { return expect(false, "a display under the pointer") }
        let frame = NSRect(
            x: screen.frame.midX - 200, y: screen.frame.midY - 200, width: 400, height: 400)
        let decoy = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        decoy.backgroundColor = NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)
        decoy.level = .floating
        decoy.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(500))
        defer { decoy.orderOut(nil) }
        expect(ScreenRecordingPermission.isGranted(), "Screen Recording granted to this run")
        do {
            let still = try await ScreenCapturer.capture(display: display)
            let expected = LookCaptureSize.pixels(
                width: Int(screen.frame.width), height: Int(screen.frame.height),
                scale: Double(screen.backingScaleFactor))
            expect(still.width == expected.width && still.height == expected.height,
                   "pixel size \(still.width) x \(still.height), expected \(expected)")
            expect(magentaShare(in: still) < 0.01, "own window left out: \(magentaShare(in: still))")
            let encoded = try await ScreenCapturer.encode(still)
            expect(encoded.data.count <= AIAttachmentBudget.maxBytes, "live still fits the budget")
            print("  live: \(still.width) x \(still.height), \(encoded.data.count) bytes as \(encoded.mimeType)")
        } catch {
            expect(false, "live capture: \(error)")
        }
    }

    /// Share of pixels that are the decoy's magenta, read from a centre crop of the still.
    static func magentaShare(in image: CGImage) -> Double {
        let side = min(image.width, image.height) / 4
        guard let crop = image.cropping(to: CGRect(
            x: image.width / 2 - side / 2, y: image.height / 2 - side / 2, width: side, height: side))
        else { return 1 }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let context = CGContext(
            data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(crop, in: CGRect(x: 0, y: 0, width: side, height: side))
        var magenta = 0
        for index in stride(from: 0, to: pixels.count, by: 4)
        where pixels[index] > 230 && pixels[index + 1] < 30 && pixels[index + 2] > 230 {
            magenta += 1
        }
        return Double(magenta) / Double(side * side)
    }
}
