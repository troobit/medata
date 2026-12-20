import XCTest

/// The colour an element's text is drawn in, read from its screenshot: XCUITest reports no colour.
enum StatusColour: String {
    case red, green, amber, none

    /// The hue of the coloured pixels in `element`, leaving out `leading` points at its left edge
    /// (a row's symbol has a colour of its own). Grey and white text, and the background, have no hue.
    @MainActor
    static func of(_ element: XCUIElement, skippingLeading leading: CGFloat = 0) -> StatusColour {
        guard let image = element.screenshot().image.cgImage else { return .none }
        let (width, height) = (image.width, image.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        let scale = CGFloat(width) / max(element.frame.width, 1)
        let firstColumn = Int(leading * scale)
        var counts: [StatusColour: Int] = [:]
        for row in 0..<height {
            for column in firstColumn..<width {
                let index = (row * width + column) * 4
                let (red, green, blue) = (Int(pixels[index]), Int(pixels[index + 1]), Int(pixels[index + 2]))
                let (high, low) = (max(red, green, blue), min(red, green, blue))
                // Strongly coloured and bright: text in a status colour, not its soft edge.
                guard high > 150, high - low > 100 else { continue }
                if green == high, red < 150 {
                    counts[.green, default: 0] += 1
                } else if red == high, blue < 110 {
                    // Red and amber differ in how much green they hold, at any brightness.
                    counts[green * 100 < red * 45 ? .red : .amber, default: 0] += 1
                }
            }
        }
        guard let most = counts.max(by: { $0.value < $1.value }), most.value >= 20 else { return .none }
        return most.key
    }
}
