import AppKit
import ScreenCaptureKit

func captureSize(_ logical: CGSize, scale: CGFloat, limit: Int) -> CGSize {
    let pixels = CGSize(width: max(1, logical.width * scale), height: max(1, logical.height * scale))
    let factor = min(1, CGFloat(limit) / pixels.width)
    return CGSize(width: max(1, (pixels.width * factor).rounded()), height: max(1, (pixels.height * factor).rounded()))
}

func captureWindow(_ number: CGWindowID, size: CGSize) -> CGImage? {
    if #available(macOS 14.0, *) { return captureWithScreenCaptureKit(number, size: size) }
    return captureWithWindowList(number, size: size)
}

@available(macOS 14.0, *)
func captureWithScreenCaptureKit(_ number: CGWindowID, size: CGSize) -> CGImage? {
    let done = DispatchSemaphore(value: 0)
    var result: CGImage?
    Task.detached {
        defer { done.signal() }
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true), let window = content.windows.first(where: { $0.windowID == number }) else { return }
        let configuration = SCStreamConfiguration()
        configuration.width = Int(size.width)
        configuration.height = Int(size.height)
        configuration.showsCursor = false
        configuration.scalesToFit = true
        configuration.ignoreShadowsSingleWindow = true
        result = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: configuration)
    }
    return done.wait(timeout: .now() + 5) == .timedOut ? nil : result
}

@available(macOS, deprecated: 14.0)
func captureWithWindowList(_ number: CGWindowID, size: CGSize) -> CGImage? {
    typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY), let symbol = dlsym(handle, "CGWindowListCreateImage") else { return nil }
    let create = unsafeBitCast(symbol, to: Create.self)
    guard let image = create(.null, CGWindowListOption.optionIncludingWindow.rawValue, number, CGWindowImageOption([.boundsIgnoreFraming, .bestResolution]).rawValue)?.takeRetainedValue() else { return nil }
    let width = Int(size.width), height = Int(size.height)
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    context.interpolationQuality = .medium
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()
}
