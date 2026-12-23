import AppKit
import SwiftUI

/// Provider logos, taken at runtime from the menu bar template images the official apps ship
/// (Claude.app, ChatGPT.app). Nothing is bundled; falls back to an SF Symbol when an app is missing.
@MainActor
enum Logos {
    private static var cache: [Provider: NSImage?] = [:]

    static func image(for provider: Provider) -> NSImage? {
        if let cached = cache[provider] { return cached }
        let (bundleIDs, fallbackPath, resource) = switch provider {
        case .claude: (["com.anthropic.claudefordesktop"], "/Applications/Claude.app", "TrayIconTemplate")
        // The ChatGPT app with Codex built in identifies as com.openai.codex.
        case .codex: (["com.openai.codex", "com.openai.chat"], "/Applications/ChatGPT.app", "chatgptTemplate")
        }
        let appURL = bundleIDs.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
            ?? URL(fileURLWithPath: fallbackPath)
        let image = Bundle(url: appURL)?.image(forResource: resource).map(trimmed)
        image?.isTemplate = true
        cache[provider] = image
        return image
    }

    /// Crops the transparent margin around the drawing. Claude's tray icon has much more of it than
    /// ChatGPT's, so at the same size its logo looked smaller.
    private static func trimmed(_ image: NSImage) -> NSImage {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return image }
        let width = cg.width, height = cg.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))

        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width where pixels[(y * width + x) * 4 + 3] > 8 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return image }
        // The bitmap rows start at the top; keep a 1-pixel border so antialiased edges aren't cut.
        let rect = CGRect(x: max(minX - 1, 0), y: max(minY - 1, 0),
                          width: min(maxX - minX + 3, width), height: min(maxY - minY + 3, height))
        guard let cropped = context.makeImage()?.cropping(to: rect) else { return image }
        let scale = CGFloat(width) / image.size.width
        return NSImage(cgImage: cropped, size: NSSize(width: rect.width / scale, height: rect.height / scale))
    }
}

struct ProviderLogo: View {
    let provider: Provider
    var size: CGFloat = 16

    var body: some View {
        Group {
            if let image = Logos.image(for: provider) {
                Image(nsImage: image).renderingMode(.template).resizable().interpolation(.high)
            } else {
                Image(systemName: provider.symbol).resizable()
            }
        }
        .aspectRatio(contentMode: .fit)
        .frame(width: size, height: size)
    }
}
